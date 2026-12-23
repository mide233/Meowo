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
  }) {
    if (scribblePoints.length < 2 || !_requireWritable()) return 0;
    final page = _page;
    if (page == null) return 0;
    final hidden = hiddenMindmapElementIds;
    final scribbleBounds = boundsOfPoints(scribblePoints).inflate(
      extraRadius + 16.0,
    );
    final toRemove = <String>{};
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) continue;
      for (final el in layer.elements) {
        if (el is! StrokeElement) continue;
        // Never break Mindmap connector edges or Study Tape occlusion strips
        // by scribbling near cards or masked answers.
        if (el.fromElementId != null || el.toElementId != null) continue;
        if (!el.highlighter && el.brush == BrushKind.tape) continue;
        if (hidden.contains(el.id)) continue;
        if (!el.visualBounds.overlaps(scribbleBounds)) continue;
        final hitRadius = extraRadius + el.width * 0.5;
        var hit = false;
        for (var i = 1; i < scribblePoints.length; i++) {
          if (strokeTouchesSegment(
            el,
            scribblePoints[i - 1],
            scribblePoints[i],
            hitRadius,
          )) {
            hit = true;
            break;
          }
        }
        if (hit) toRemove.add(el.id);
      }
    }
    if (toRemove.isEmpty) return 0;
    final nextLayers = [
      for (final layer in page.layers)
        if (!layer.visible || layer.locked)
          layer
        else
          layer.copyWith(
            elements: [
              for (final el in layer.elements)
                if (!toRemove.contains(el.id)) el,
            ],
          ),
    ];
    _selectedIds.removeAll(toRemove);
    _applyPageChange(
      page.copyWith(layers: nextLayers),
      label: 'scribble_erase',
    );
    return toRemove.length;
  }

  /// Applies a semantic [CardTint] to all selected [TextElement]s in 1 atomic
  /// Undoable step.
  int setSelectedCardTint(CardTint tint) {
    if (!_requireWritable()) return 0;
    _commitLiveGestures();
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return 0;
    final replacements = <String, CanvasElement>{};
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) continue;
      for (final el in layer.elements) {
        if (_selectedIds.contains(el.id) &&
            el is TextElement &&
            el.cardTint != tint) {
          replacements[el.id] = el.copyWith(cardTint: tint);
        }
      }
    }
    if (replacements.isEmpty) return 0;
    _applyPageChange(
      _replaceElements(page, replacements),
      label: 'card_tint',
    );
    return replacements.length;
  }

  void _pruneFoldedMindmapRoots(PageModel after) {
    if (_foldedMindmapRoots.isEmpty) return;
    final g = MindmapGraph.fromPage(after);
    _foldedMindmapRoots.removeWhere(
      (id) => !(g.childrenById[id]?.isNotEmpty ?? false),
    );
    _invalidateMindmapFoldCache();
  }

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
  bool tryToggleTapeAt(ui.Offset pagePoint, {PageModel? targetPage}) {
    if (_disposed) return false;
    final page = targetPage ?? _page;
    if (page == null) return false;
    for (final layer in page.layers.reversed) {
      if (!layer.visible) continue;
      for (final el in layer.elements.reversed) {
        if (el is StrokeElement && !el.highlighter && el.brush == BrushKind.tape) {
          final radius = math.max(12.0, el.width * 1.45);
          if (strokeTouches(el, pagePoint, radius)) {
            if (!_revealedTapeIds.remove(el.id)) {
              _revealedTapeIds.add(el.id);
            }
            _notify();
            return true;
          }
        }
      }
    }
    return false;
  }

  void _pruneDeletedTapeIds(PageModel before, PageModel after) {
    if (_revealedTapeIds.isEmpty) return;
    final remaining = <String>{};
    for (final layer in after.layers) {
      for (final el in layer.elements) {
        if (el is StrokeElement && !el.highlighter && el.brush == BrushKind.tape) {
          remaining.add(el.id);
        }
      }
    }
    for (final layer in before.layers) {
      for (final el in layer.elements) {
        if (el is StrokeElement &&
            !el.highlighter &&
            el.brush == BrushKind.tape &&
            !remaining.contains(el.id)) {
          _revealedTapeIds.remove(el.id);
        }
      }
    }
  }

  /// Toggles visibility of all Study Tape strips on the active page at once.
  void toggleAllTapeVisibility() {
    if (_disposed) return;
    final page = _page;
    if (page == null) return;
    final ids = <String>[];
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      for (final el in layer.elements) {
        if (el is StrokeElement && !el.highlighter && el.brush == BrushKind.tape) {
          ids.add(el.id);
        }
      }
    }
    if (ids.isEmpty) return;
    final allRevealed = ids.every(_revealedTapeIds.contains);
    if (allRevealed) {
      _revealedTapeIds.removeAll(ids);
    } else {
      _revealedTapeIds.addAll(ids);
    }
    _notify();
  }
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
  bool beginInlineEditText(String id) {
    if (!_requireWritable()) return false;
    if (_inlineEditingElementId == id) return true;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final owner = _layerContainingElement(page, id);
    if (owner == null) return false;
    if (!owner.visible) {
      _notice('layer_hidden');
      return false;
    }
    if (owner.locked) {
      _notice('layer_locked');
      return false;
    }
    final element = page.elementById(id);
    if (element is! TextElement) return false;
    _selectedIds
      ..clear()
      ..add(id);
    _inlineEditingElementId = id;
    _notify();
    return true;
  }

  void _discardEphemeralNewCard(String id) {
    final connectorId = _ephemeralNewConnectorId;
    _ephemeralNewCardId = null;
    _ephemeralNewConnectorId = null;
    final page = _page;
    if (page == null || readOnly) return;
    final current = page.elementById(id);
    if (current is! TextElement || current.markdown.trim().isNotEmpty) return;
    // If the top undo entry is our just-created card, unwind it cleanly so
    // cancelling leaves zero ghost card, zero dangling arrow, and clean Undo!
    if (_undoStack.isNotEmpty &&
        (_undoStack.last.label == 'mindmap_add_child' ||
            _undoStack.last.label == 'mindmap_add_sibling' ||
            _undoStack.last.label == 'quick_canvas_card')) {
      final entry = _undoStack.removeLast();
      entry.undo();
      _selectedIds.remove(id);
      if (connectorId != null) _selectedIds.remove(connectorId);
      _notify();
      return;
    }
    final removeIds = <String>{id, ?connectorId};
    final nextLayers = <PageLayer>[
      for (final layer in page.layers)
        layer.locked
            ? layer
            : layer.copyWith(
                elements: [
                  for (final el in layer.elements)
                    if (!removeIds.contains(el.id)) el,
                ],
              ),
    ];
    _selectedIds.removeAll(removeIds);
    _applyPageChange(
      page.copyWith(layers: nextLayers),
      label: 'discard_empty_card',
    );
  }

  /// Commits inline text edits atomically into one undoable history entry.
  void commitInlineEditText(
    String id,
    String markdown, {
    double? x,
    double? y,
    double? width,
    double? height,
  }) {
    final wasEditing = _inlineEditingElementId == id;
    final wasEphemeral = _ephemeralNewCardId == id;
    if (wasEditing) {
      _inlineEditingElementId = null;
      _inlineCommitHook = null;
    }
    if (wasEphemeral) {
      if (markdown.trim().isEmpty) {
        _discardEphemeralNewCard(id);
        return;
      }
      _ephemeralNewCardId = null;
      _ephemeralNewConnectorId = null;
    }
    if (_disposed || readOnly) {
      if (wasEditing) _notify();
      return;
    }
    final page = _page;
    if (page == null) {
      if (wasEditing) _notify();
      return;
    }
    final owner = _layerContainingElement(page, id);
    if (owner == null || !owner.visible || owner.locked) {
      if (wasEditing) _notify();
      return;
    }
    final element = page.elementById(id);
    if (element is! TextElement) {
      if (wasEditing) _notify();
      return;
    }
    final nextX = (x != null && x.isFinite) ? x : element.x;
    final nextY = (y != null && y.isFinite) ? y : element.y;
    final nextW = (width != null && width.isFinite)
        ? width.clamp(140.0, _meta.isInfinite ? 1200.0 : page.width).toDouble()
        : element.w;
    final nextH = (height != null && height.isFinite && height > element.h)
        ? height
              .clamp(
                element.h,
                _meta.isInfinite
                    ? 4000.0
                    : math.max(element.h, page.height - nextY),
              )
              .toDouble()
        : element.h;
    if (element.markdown == markdown &&
        (nextX - element.x).abs() < 0.5 &&
        (nextY - element.y).abs() < 0.5 &&
        (nextW - element.w).abs() < 0.5 &&
        (nextH - element.h).abs() < 0.5) {
      if (wasEditing) _notify();
      return;
    }
    _applyPageChange(
      _replaceElements(page, {
        id: element.copyWith(
          markdown: markdown,
          x: nextX,
          y: nextY,
          w: nextW,
          h: nextH,
        ),
      }),
      label: 'text',
    );
  }

  /// Updates an active OneNote-style note container's position or column width
  /// smoothly (with Undo/Redo support).
  void updateTextContainerGeometry(
    String id, {
    double? x,
    double? y,
    double? w,
    double? h,
  }) {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null) return;
    final owner = _layerContainingElement(page, id);
    if (owner == null || !owner.visible || owner.locked) return;
    final element = page.elementById(id);
    if (element is! TextElement) return;
    final nextX = (x != null && x.isFinite) ? x : element.x;
    final nextY = (y != null && y.isFinite) ? y : element.y;
    final nextW = (w != null && w.isFinite)
        ? w.clamp(140.0, _meta.isInfinite ? 1200.0 : page.width).toDouble()
        : element.w;
    final nextH = (h != null && h.isFinite)
        ? h.clamp(40.0, _meta.isInfinite ? 4000.0 : page.height).toDouble()
        : element.h;
    if ((nextX - element.x).abs() < 0.5 &&
        (nextY - element.y).abs() < 0.5 &&
        (nextW - element.w).abs() < 0.5 &&
        (nextH - element.h).abs() < 0.5) {
      return;
    }
    _applyPageChange(
      _replaceElements(page, {
        id: element.copyWith(x: nextX, y: nextY, w: nextW, h: nextH),
      }),
      label: 'move',
    );
  }

  void cancelInlineEditText() {
    final editingId = _inlineEditingElementId;
    if (editingId == null) return;
    _inlineEditingElementId = null;
    _inlineCommitHook = null;
    if (_ephemeralNewCardId == editingId) {
      _discardEphemeralNewCard(editingId);
      return;
    }
    _notify();
  }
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
  String? customPageLabelForDocumentIndex(int documentIndex) {
    if (_disposed || !_meta.isBook) return null;
    return _readerLabelIndex.customLabelForDocumentIndex(
      documentIndex,
      _pages,
    );
  }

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
  void requestFocusWorldPoint(ui.Offset worldPoint, {double minZoom = 1.0}) {
    if (_disposed || !worldPoint.dx.isFinite || !worldPoint.dy.isFinite) return;
    _pendingCanvasFocusPoint = worldPoint;
    _pendingCanvasFocusMinZoom = minZoom.clamp(0.4, 4.0).toDouble();
    _canvasFocusGeneration++;
    _notify();
  }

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

  void _notify() {
    if (_disposed) return;
    if (toolNotifier.value != _tool) {
      toolNotifier.value = _tool;
    }
    chromeNotifier.value++;
    notifyListeners();
  }

  /// Notifies canvas/surface listeners without bumping [chromeNotifier] so
  /// high-frequency 120Hz mid-gesture transforms and erases never rebuild
  /// top-level editor chrome, shortcuts, or docked panels.
  void _notifyCanvasOnly() {
    if (!_disposed) notifyListeners();
  }

  /// Defers [notifyListeners] to the next event-loop turn so callers invoked
  /// during Flutter's build or `LayoutBuilder` layout phases never re-enter
  /// `markNeedsBuild()` (which corrupts `BuildOwner` in release mode and can
  /// freeze `EditorScreen`).
  void _scheduleDeferredNotify({bool canvasOnly = false}) {
    if (_disposed || _deferredNotifyTimer != null) return;
    _deferredNotifyTimer = Timer(Duration.zero, () {
      _deferredNotifyTimer = null;
      if (canvasOnly) {
        _notifyCanvasOnly();
      } else {
        _notify();
      }
    });
  }

  void _notice(String code) {
    if (_disposed) return;
    notice.value = null;
    notice.value = code;
  }

  void _onAssetCacheChanged() {
    _notify();
  }

  // ---------------------------------------------------------------------------
  // Loading and page navigation
  // ---------------------------------------------------------------------------

  Future<void> initialize() async {
    if (_disposed) return;
    _loading = true;
    _loadError = null;
    _bookSearchGeneration++;
    _clearBookSearchFields();
    _clearTextSelectionState();
    _additiveSelection = false;
    if (_meta.isBook) {
      _readerMode = true;
      _tool = EditorTool.hand;
    }
    Map<String, String>? prefetchedSettings;
    if (repository.runtimeType == MeowoRepository) {
      try {
        prefetchedSettings = repository.listSettingsSync();
      } catch (_) {
        prefetchedSettings = null;
      }
    }
    _loadReaderLayoutFromStorage(prefetchedSettings);
    _loadReadingThemeFromStorage(prefetchedSettings);
    _loadPaperToneFromStorage(prefetchedSettings);
    _loadBookmarksFromStorage();
    _loadRecentColorsFromStorage(prefetchedSettings);
    _loadInkGesturePrefsFromStorage(prefetchedSettings);
    _loadCustomStampsFromStorage(prefetchedSettings);
    final startIndex = _meta.isBook ? _savedReadingStartIndex() : 0;
    try {
      _setPageModelFromSource(startIndex);
      _loading = false;
    } catch (error) {
      _loading = false;
      _loadError = error.toString();
    }
    _notify();
    if (_meta.isBook && !readOnly && !(_meta.book?.encrypted ?? false)) {
      unawaited(_runBackgroundBookIndexing());
    }
  }

  Future<void> _runBackgroundBookIndexing() async {
    if (_disposed || _bookIndexingStarted || readOnly) return;
    final book = _meta.book;
    if (!_meta.isBook || book == null || book.encrypted) return;
    _bookIndexingStarted = true;
    try {
      while (!_disposed) {
        final status = await repository.indexBookPagesStep(
          documentId,
          batchSize: 16,
        );
        if (_disposed || status.done) break;
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
    } catch (_) {
      // Best-effort background full-text indexing: never disrupt reading.
    }
  }

  PageModel _normalizedIndex(PageModel page, int index) =>
      page.index == index ? page : page.copyWith(index: index);

  PageModel _cachePage(PageModel page) {
    _pageCache.remove(page.id);
    _pageCache[page.id] = page;
    while (_pageCache.length > _maxCachedPages) {
      String? victim;
      for (final key in _pageCache.keys) {
        if (key != _page?.id) {
          victim = key;
          break;
        }
      }
      if (victim == null) break;
      _pageCache.remove(victim);
    }
    return page;
  }

  PageModel _pageModelFor(PageSummary summary) {
    final cached = _pageCache[summary.id];
    if (cached != null) {
      final normalized = _normalizedIndex(cached, summary.index);
      _pageCache.remove(summary.id);
      _pageCache[summary.id] = normalized;
      return normalized;
    }
    final pendingPage = _pending.upsertPages[summary.id];
    if (pendingPage != null) {
      return _cachePage(_normalizedIndex(pendingPage, summary.index));
    }
    final loaded = repository.getPage(documentId, pageId: summary.id);
    return _cachePage(_normalizedIndex(loaded, summary.index));
  }

  void _setPageModelFromSource(int index) {
    final model = _pageModelFor(_pages[index]);
    _commitLiveGestures();
    _pageIndex = index;
    _page = model;
    if (_meta.isBook && _readerMode) {
      _readingPace.onPageVisible(index);
    }
    final previousActive = _activeLayerId;
    if (previousActive == null || model.layerById(previousActive) == null) {
      _activeLayerId = model.layers.isEmpty ? null : model.layers.first.id;
    }
    _selectedIds.clear();
    _foldedMindmapRoots.clear();
    _invalidateMindmapFoldCache();
    _ephemeralNewCardId = null;
    _ephemeralNewConnectorId = null;
    _clearTextSelectionState();
    _resetTransformState();
    _resetEraseState();
    _schedulePageResources(model);
    _scheduleReaderData();
  }

  void _schedulePageResources(PageModel page, {bool includeVector = true}) {
    if (_isScrollReaderActive) {
      // The continuous reader owns a multi-page resource window; keep its
      // retained assets/vectors instead of shrinking to the paged single page.
      _clampScrollWindowToPages();
      _applyReaderWindowAssets();
      if (includeVector) _scheduleScrollVectors();
      return;
    }
    final ids = _assetIdsFor(page);
    assetCache.retain(ids);
    unawaited(assetCache.loadMany(ids));
    if (includeVector) unawaited(_loadVectorFor(page));
  }

  /// Commits any active inline card text edit or live stroke/transform gesture
  /// cleanly before switching modes (e.g., Mindmap Presentation Mode).
  void commitActiveInlineEdit() => _commitLiveGestures();

  void _commitLiveGestures() {
    if (_disposed) return;
    if (_inlineEditingElementId != null && !_committingInline) {
      _committingInline = true;
      try {
        final hook = _inlineCommitHook;
        _inlineCommitHook = null;
        if (hook != null) {
          hook();
        } else {
          _inlineEditingElementId = null;
        }
      } finally {
        _committingInline = false;
      }
    }
    if (_eraseBeforePage != null) {
      eraseEnd();
    }
    if (_transformBeforePage != null) {
      endSelectionTransform();
    }
  }

  Set<String> _assetIdsFor(PageModel page) {
    if (identical(_assetIdsPage, page)) return _assetIdsCache;
    final ids = <String>{};
    if (page.sourceAssetId != null) ids.add(page.sourceAssetId!);
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      for (final element in layer.elements) {
        if (element is ImageElement && element.assetId.isNotEmpty) {
          ids.add(element.assetId);
        }
      }
    }
    _assetIdsPage = page;
    _assetIdsCache = Set.unmodifiable(ids);
    return _assetIdsCache;
  }

  double _baseRasterScaleFor(double width, double height) {
    final longest = math.max(1.0, math.max(width, height));
    // Target ~1800 px on the long edge (crisp Retina/tablet base image, <= ~12 MiB RGBA).
    return (1800.0 / longest).clamp(0.5, 2.5).toDouble();
  }

  final List<({BookRasterTile tile, Timer timer})> _retiredZoomTiles = [];

  void _retireZoomTile(BookRasterTile? tile) {
    if (tile == null || tile.isDisposed) return;
    if (_disposed) {
      tile.dispose();
      return;
    }
    late final ({BookRasterTile tile, Timer timer}) entry;
    final timer = Timer(const Duration(milliseconds: 260), () {
      _retiredZoomTiles.remove(entry);
      tile.dispose();
    });
    entry = (tile: tile, timer: timer);
    _retiredZoomTiles.add(entry);
  }

  void _clearZoomTile() {
    _zoomTileGeneration++;
    _zoomTileTimer?.cancel();
    _zoomTileTimer = null;
    _retireZoomTile(_zoomTile);
    _zoomTile = null;
  }

  void _clearScrollZoomTiles({bool notify = false}) {
    _scrollZoomTileGeneration++;
    _scrollZoomTileTimer?.cancel();
    _scrollZoomTileTimer = null;
    if (_scrollZoomTiles.isEmpty) return;
    for (final tile in _scrollZoomTiles.values) {
      _retireZoomTile(tile);
    }
    _scrollZoomTiles.clear();
    if (notify && !_disposed) _notifyCanvasOnly();
  }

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
  ) {
    if (_disposed || !repository.supportsNativeRgbaRender) return;
    final book = _meta.book;
    final sourceIndex = page.sourceIndex;
    if (book == null ||
        book.encrypted ||
        page.isNotePage ||
        sourceIndex == null ||
        sourceIndex < 0 ||
        sourceIndex >= book.pageCount) {
      return;
    }
    final base = _rasters[page.id];
    final baseScale = base?.scale ?? _baseRasterScaleFor(page.width, page.height);
    if (effectiveScale <= baseScale * 1.15) {
      if (_zoomTile != null && _zoomTile!.pageId == page.id) {
        _clearZoomTile();
        _scheduleDeferredNotify(canvasOnly: true);
      }
      return;
    }
    final clampedRect = visiblePageRect.intersect(
      ui.Rect.fromLTWH(0, 0, page.width, page.height),
    );
    if (clampedRect.isEmpty) return;

    // Pad slightly around viewport so tiny pans stay inside the sharp tile,
    // then cap scale against the padded rect so the entire visible viewport
    // fits within 2048x2048 without clipping the bottom/right edge.
    final padX = clampedRect.width * 0.12;
    final padY = clampedRect.height * 0.12;
    final padded = ui.Rect.fromLTRB(
      (clampedRect.left - padX).clamp(0.0, page.width),
      (clampedRect.top - padY).clamp(0.0, page.height),
      (clampedRect.right + padX).clamp(0.0, page.width),
      (clampedRect.bottom + padY).clamp(0.0, page.height),
    );

    var targetScale = effectiveScale.clamp(baseScale, 8.0).toDouble();
    final maxDim = math.max(padded.width, padded.height);
    if (maxDim * targetScale > 2048.0) {
      targetScale = (2048.0 / maxDim).clamp(baseScale, 8.0).toDouble();
    }
    if (targetScale <= baseScale * 1.1) {
      if (_zoomTile != null && _zoomTile!.pageId == page.id) {
        _clearZoomTile();
        _scheduleDeferredNotify(canvasOnly: true);
      }
      return;
    }

    final existing = _zoomTile;
    if (existing != null &&
        !existing.isDisposed &&
        existing.pageId == page.id &&
        (existing.scale - targetScale).abs() < 0.12 &&
        existing.pageRect.contains(clampedRect.topLeft) &&
        existing.pageRect.contains(clampedRect.bottomRight)) {
      return;
    }

    // Match native fz_round_rect bounds so C++ never truncates out_w < clipW
    // and stretches the returned image into an oversized actualPageRect.
    final pagePxW = math.max(1, (page.width * targetScale).floor());
    final pagePxH = math.max(1, (page.height * targetScale).floor());
    final clipX = (padded.left * targetScale).floor().clamp(0, pagePxW - 1);
    final clipY = (padded.top * targetScale).floor().clamp(0, pagePxH - 1);
    final clipRight = (padded.right * targetScale).ceil().clamp(clipX + 1, pagePxW);
    final clipBottom = (padded.bottom * targetScale).ceil().clamp(clipY + 1, pagePxH);
    final clipW = (clipRight - clipX).clamp(1, 2048);
    final clipH = (clipBottom - clipY).clamp(1, 2048);
    final actualPageRect = ui.Rect.fromLTWH(
      clipX / targetScale,
      clipY / targetScale,
      clipW / targetScale,
      clipH / targetScale,
    );

    final generation = ++_zoomTileGeneration;
    _zoomTileTimer?.cancel();
    _zoomTileTimer = Timer(const Duration(milliseconds: 70), () {
      unawaited(
        _runZoomTileRender(
          pageId: page.id,
          sourceIndex: sourceIndex,
          scale: targetScale,
          clipX: clipX,
          clipY: clipY,
          clipW: clipW,
          clipH: clipH,
          pageRect: actualPageRect,
          generation: generation,
        ),
      );
    });
  }

  Future<void> _runZoomTileRender({
    required String pageId,
    required int sourceIndex,
    required double scale,
    required int clipX,
    required int clipY,
    required int clipW,
    required int clipH,
    required ui.Rect pageRect,
    required int generation,
  }) async {
    try {
      final rendered = await repository.renderBookPageRgba(
        documentId,
        sourceIndex,
        scale: scale,
        clipX: clipX,
        clipY: clipY,
        clipW: clipW,
        clipH: clipH,
      );
      if (_disposed || generation != _zoomTileGeneration || _page?.id != pageId) {
        return;
      }
      if (rendered == null) return;
      final image = await decodeRgbaImage(
        rendered.pixels,
        rendered.width,
        rendered.height,
      );
      if (_disposed || generation != _zoomTileGeneration || _page?.id != pageId) {
        image.dispose();
        return;
      }
      _retireZoomTile(_zoomTile);
      _zoomTile = BookRasterTile(
        pageId: pageId,
        image: image,
        pageRect: pageRect,
        scale: scale,
      );
      _notifyCanvasOnly();
    } catch (_) {
      // Base raster remains crisp and visible if tile render fails.
    }
  }

  Future<void> _loadVectorFor(PageModel page) async {
    final book = _meta.book;
    final sourceIndex = page.sourceIndex;
    final key = page.id;
    if (_zoomTile != null && _zoomTile!.pageId != key) {
      _clearZoomTile();
    }
    final canRgba =
        repository.supportsNativeRgbaRender &&
        book != null &&
        !book.encrypted &&
        !page.isNotePage &&
        sourceIndex != null &&
        sourceIndex >= 0 &&
        sourceIndex < book.pageCount;
    if (canRgba) {
      final generation = ++_vectorGeneration;
      _rasters.retain({key});
      if (_rasters[key] != null) {
        _notifyCanvasOnly();
        return;
      }
      final scale = _baseRasterScaleFor(page.width, page.height);
      final loaded = await _rasters.load(key, () async {
        final rendered = await repository.renderBookPageRgba(
          documentId,
          sourceIndex,
          scale: scale,
        );
        if (rendered == null) return null;
        final image = await decodeRgbaImage(
          rendered.pixels,
          rendered.width,
          rendered.height,
        );
        return BookRasterCache.wrap(
          image,
          ui.Size(page.width, page.height),
          scale,
        );
      });
      if (_disposed || generation != _vectorGeneration || _page?.id != key) return;
      if (loaded != null) {
        _notifyCanvasOnly();
      }
    } else {
      _vectorGeneration++;
      _rasters.retain(const {});
    }
  }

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

  String? _readSetting(String key, Map<String, String>? prefetched) =>
      prefetched != null ? prefetched[key] : repository.getSetting(key);

  void _loadPaperToneFromStorage([Map<String, String>? prefetched]) {
    try {
      _paperTone = decodePaperTone(
        _readSetting(paperToneSettingKey, prefetched),
      );
    } catch (_) {
      _paperTone = PaperTone.paper;
    }
  }

  void setPaperTone(PaperTone next) {
    if (_disposed || _paperTone == next) return;
    _paperTone = next;
    if (!readOnly) {
      try {
        repository.setSetting(paperToneSettingKey, encodePaperTone(next));
      } catch (_) {}
    }
    _notify();
  }

  /// Toggles a GFM task checkbox (`- [ ]` <-> `- [x]`) directly on the canvas
  /// when [pagePoint] lands on a checkbox inside a visible [TextElement] or the
  /// paged [PageBody]. Returns `true` when toggled (with full Undo/Redo).
  bool tryToggleTaskCheckboxAt(ui.Offset pagePoint) {
    if (_disposed || readOnly) return false;
    final page = _page;
    if (page == null) return false;
    final hiddenIds = hiddenMindmapElementIds;
    for (var li = page.layers.length - 1; li >= 0; li--) {
      final layer = page.layers[li];
      if (!layer.visible || layer.locked) continue;
      for (var ei = layer.elements.length - 1; ei >= 0; ei--) {
        final el = layer.elements[ei];
        if (hiddenIds.contains(el.id)) continue;
        if (el is! TextElement) continue;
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
        final hitIdx = hitTestMarkdownTaskCheckbox(
          rect: rect,
          markdown: el.markdown,
          fontSize: el.fontSize,
          lineHeight: el.lineHeight,
          align: el.align,
          point: localPoint,
        );
        if (hitIdx != null) {
          final nextMd = toggleMarkdownTaskAt(el.markdown, hitIdx);
          if (nextMd == el.markdown) return false;
          final nextEl = el.copyWith(markdown: nextMd);
          final nextLayer = layer.copyWith(
            elements: [
              for (var k = 0; k < layer.elements.length; k++)
                k == ei ? nextEl : layer.elements[k],
            ],
          );
          final after = page.copyWith(
            layers: [
              for (var k = 0; k < page.layers.length; k++)
                k == li ? nextLayer : page.layers[k],
            ],
          );
          _applyPageChange(after, label: 'toggle_task');
          return true;
        }
      }
    }
    final body = _meta.isInfinite ? null : page.body;
    if (body != null && body.markdown.isNotEmpty) {
      final rect = ui.Rect.fromLTWH(body.x, body.y, body.w, body.h);
      final hitIdx = hitTestMarkdownTaskCheckbox(
        rect: rect,
        markdown: body.markdown,
        fontSize: body.fontSize,
        lineHeight: body.lineHeight,
        align: body.align,
        point: pagePoint,
      );
      if (hitIdx != null) {
        final nextMd = toggleMarkdownTaskAt(body.markdown, hitIdx);
        if (nextMd == body.markdown) return false;
        final after = page.copyWith(body: body.copyWith(markdown: nextMd));
        _applyPageChange(after, label: 'toggle_task');
        return true;
      }
    }
    return false;
  }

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
  }) {
    if (_disposed || readOnly || taskIndex < 0) return false;
    final page = _page;
    if (page == null || page.id != pageId) return false;

    String? verifiedToggle(String markdown) {
      if (expectedCompleted != null || expectedText != null) {
        final lines = markdown.split('\n');
        final regex = RegExp(
          r'^(\s*(?:>\s*)*(?:[-*+]|\d+[.)])\s+\[)([ xX])(\](?=[ \t]))(.*)$',
        );
        var seen = 0;
        String? fence;
        for (final line in lines) {
          final trimmed = line.trimLeft();
          if (fence == null) {
            if (trimmed.startsWith('```')) {
              fence = '```';
              continue;
            }
            if (trimmed.startsWith('~~~')) {
              fence = '~~~';
              continue;
            }
          } else {
            if (trimmed.startsWith(fence)) fence = null;
            continue;
          }
          final m = regex.firstMatch(line);
          if (m == null) continue;
          if (seen == taskIndex) {
            final actualDone = m.group(2)!.toLowerCase() == 'x';
            final actualText = (m.group(4) ?? '').trim();
            if (expectedCompleted != null && actualDone != expectedCompleted) {
              return null;
            }
            if (expectedText != null && actualText != expectedText.trim()) {
              return null;
            }
            break;
          }
          seen++;
        }
      }
      final nextMd = toggleMarkdownTaskAt(markdown, taskIndex);
      return nextMd == markdown ? null : nextMd;
    }

    if (elementId == null) {
      final body = page.body;
      if (body == null) return false;
      final nextMd = verifiedToggle(body.markdown);
      if (nextMd == null) return false;
      _applyPageChange(
        page.copyWith(body: body.copyWith(markdown: nextMd)),
        label: 'toggle_task',
      );
      return true;
    }
    for (var li = 0; li < page.layers.length; li++) {
      final layer = page.layers[li];
      if (!layer.visible || layer.locked) continue;
      for (var ei = 0; ei < layer.elements.length; ei++) {
        final el = layer.elements[ei];
        if (el.id == elementId && el is TextElement) {
          final nextMd = verifiedToggle(el.markdown);
          if (nextMd == null) return false;
          final nextEl = el.copyWith(markdown: nextMd);
          final nextLayer = layer.copyWith(
            elements: [
              for (var k = 0; k < layer.elements.length; k++)
                k == ei ? nextEl : layer.elements[k],
            ],
          );
          final after = page.copyWith(
            layers: [
              for (var k = 0; k < page.layers.length; k++)
                k == li ? nextLayer : page.layers[k],
            ],
          );
          _applyPageChange(after, label: 'toggle_task');
          return true;
        }
      }
    }
    return false;
  }

  /// Synchronizes an externally persisted [updated] page (e.g., from To Do
  /// 2-way task toggle on a non-active page) into this controller's cache so
  /// switching back to that page never serves stale data!
  void syncExternalPage(PageModel updated) {
    if (_disposed) return;
    if (_pageCache.containsKey(updated.id) || _page?.id == updated.id) {
      _cachePage(updated);
    }
    if (_page?.id == updated.id) {
      _page = updated;
    }
    _thumbnails.invalidatePage(updated.id);
    _notify();
  }

  /// Returns the target document title if [pagePoint] lands on a rendered
  /// `[[Wiki-Link]]` inside any visible [TextElement] (including rotated text
  /// boxes) or the paged [PageBody]. Safe in both writable and read-only modes.
  String? hitTestWikiLinkAt(ui.Offset pagePoint, {PageModel? targetPage}) {
    if (_disposed) return null;
    final page = targetPage ?? _page;
    if (page == null) return null;
    final hiddenIds = hiddenMindmapElementIds;
    for (var li = page.layers.length - 1; li >= 0; li--) {
      final layer = page.layers[li];
      if (!layer.visible || layer.opacity <= 0.01) continue;
      for (var ei = layer.elements.length - 1; ei >= 0; ei--) {
        final el = layer.elements[ei];
        if (hiddenIds.contains(el.id)) continue;
        if (el is! TextElement ||
            el.opacity <= 0.01 ||
            !el.markdown.contains('[[')) {
          continue;
        }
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
        final target = hitTestMarkdownWikiLink(
          rect: rect,
          markdown: el.markdown,
          fontSize: el.fontSize,
          lineHeight: el.lineHeight,
          align: el.align,
          point: localPoint,
        );
        if (target != null) return target;
      }
    }
    final body = _meta.isInfinite ? null : page.body;
    if (body != null && body.markdown.contains('[[')) {
      final rect = ui.Rect.fromLTWH(body.x, body.y, body.w, body.h);
      final target = hitTestMarkdownWikiLink(
        rect: rect,
        markdown: body.markdown,
        fontSize: body.fontSize,
        lineHeight: body.lineHeight,
        align: body.align,
        point: pagePoint,
      );
      if (target != null) return target;
    }
    return null;
  }

  /// Bulk duplicates all selected non-source pages in ascending order.
  Future<int> bulkDuplicatePages(Set<String> pageIds) async {
    if (_disposed || readOnly || pageIds.isEmpty) return 0;
    final targets = [
      for (final p in _pages)
        if (pageIds.contains(p.id) && (!_meta.isBook || p.isNotePage)) p.id,
    ];
    var count = 0;
    for (final id in targets) {
      if (_disposed) break;
      final idx = _pages.indexWhere((p) => p.id == id);
      if (idx < 0) continue;
      if (!await goToPage(idx)) break;
      if (!duplicateCurrentPage()) break;
      count++;
    }
    return count;
  }

  /// Bulk deletes selected removable pages while guaranteeing at least 1 page
  /// remains and never touching immutable book source pages.
  Future<int> bulkDeletePages(Set<String> pageIds) async {
    if (_disposed || readOnly || pageIds.isEmpty) return 0;
    final removable = [
      for (final p in _pages)
        if (pageIds.contains(p.id) && (!_meta.isBook || p.isNotePage)) p.id,
    ];
    final maxAllowed = _pages.length - 1;
    if (maxAllowed <= 0 || removable.isEmpty) return 0;
    final toDelete = removable.length > maxAllowed
        ? removable.sublist(0, maxAllowed)
        : removable;
    var count = 0;
    for (final id in toDelete.reversed) {
      if (_disposed || _pages.length <= 1) break;
      final idx = _pages.indexWhere((p) => p.id == id);
      if (idx < 0) continue;
      if (!await goToPage(idx)) break;
      if (!deleteCurrentPage()) break;
      count++;
    }
    return count;
  }

  void _loadReadingThemeFromStorage([Map<String, String>? prefetched]) {
    if (!_meta.isBook) {
      _readingTheme = ReadingTheme.paper;
      return;
    }
    try {
      _readingTheme = decodeReadingTheme(
        _readSetting(readerThemeSettingKey, prefetched),
      );
    } catch (_) {
      _readingTheme = ReadingTheme.paper;
    }
  }

  void setReadingTheme(ReadingTheme next) {
    if (_disposed || !_meta.isBook || _readingTheme == next) return;
    _readingTheme = next;
    if (!readOnly) {
      try {
        repository.setSetting(
          readerThemeSettingKey,
          encodeReadingTheme(next),
        );
      } catch (_) {
        // Keep in-memory theme choice even if workspace setting write fails.
      }
    }
    _notify();
  }

  void _loadReaderLayoutFromStorage([Map<String, String>? prefetched]) {
    if (!_meta.isBook) {
      _readerLayout = ReaderLayout.paged;
      return;
    }
    try {
      _readerLayout = decodeReaderLayout(
        _readSetting(readerLayoutSettingKey, prefetched),
      );
    } catch (_) {
      _readerLayout = ReaderLayout.paged;
    }
  }

  void setReaderLayout(ReaderLayout layout) {
    if (_disposed || !_meta.isBook) return;
    if (_readerLayout == layout) return;
    // Commit any active live gesture before validating pending edits so an
    // uncommitted drag/erase cannot be silently dropped when entering scroll.
    _commitLiveGestures();
    // Entering continuous scroll requires a clean flush: callers must flush
    // pending edits first (the screen does this before switching).
    if (layout == ReaderLayout.scroll &&
        (_saveStatus == SaveStatus.failed || _pending.isNotEmpty)) {
      return;
    }
    _readerLayout = layout;
    _debugReaderLayoutSwitches++;
    if (!readOnly) {
      try {
        repository.setSetting(
          readerLayoutSettingKey,
          encodeReaderLayout(layout),
        );
      } catch (_) {
        // Layout persistence is best effort and must never break reading.
      }
    }
    if (layout == ReaderLayout.scroll) {
      _selectedIds.clear();
      _additiveSelection = false;
      _tool = EditorTool.hand;
      _clearTextSelectionState();
      _resetTransformState();
      _resetEraseState();
      _vectorGeneration++;
      _scrollVectorGeneration++;
      _readerWindowGeneration++;
      _scrollAnchorIndex = _pageIndex;
      _readerAnchorGeneration++;
      _scrollWindow.clear();
      _scrollRasters.clear();
      _rasters.clear();
      _clearZoomTile();
      _clearScrollZoomTiles();
      _readerScrollAnchorCandidatePageId = null;
      _scheduleReaderData();
    } else {
      _scrollVectorGeneration++;
      _readerWindowGeneration++;
      _readerAnchorGeneration++;
      _scrollWindow.clear();
      _scrollRasters.clear();
      _clearScrollZoomTiles();
      _readerScrollAnchorCandidatePageId = null;
      _clearTextSelectionState();
      final page = _page;
      if (page != null) {
        _schedulePageResources(page);
      }
      _scheduleReaderData();
    }
    _notify();
  }

  PageModel? peekReaderPage(int index) {
    if (_disposed || index < 0 || index >= _pages.length) return null;
    final summary = _pages[index];
    final current = _page;
    if (current != null && current.id == summary.id) {
      return _normalizedIndex(current, index);
    }
    final cached = _pageCache[summary.id];
    if (cached != null) return _normalizedIndex(cached, index);
    final pending = _pending.upsertPages[summary.id];
    if (pending != null) return _normalizedIndex(pending, index);
    return null;
  }

  Future<PageModel?> loadReaderPageModel(
    int index, {
    bool Function()? shouldLoad,
  }) {
    if (_disposed || index < 0 || index >= _pages.length) {
      return Future.value(null);
    }
    final cached = peekReaderPage(index);
    if (cached != null) {
      if (_isScrollReaderActive) _applyReaderWindowAssets(extraIndex: index);
      return Future.value(cached);
    }
    final summary = _pages[index];
    final pageId = summary.id;
    final existing = _readerPageLoadsInFlight[pageId];
    if (existing != null) {
      existing.waiters.add(shouldLoad);
      return existing.future;
    }
    final task = _ReaderPageLoadTask();
    task.waiters.add(shouldLoad);
    _readerPageLoadsInFlight[pageId] = task;
    unawaited(_driveReaderPageLoad(task, index, pageId));
    return task.future;
  }

  void _finishReaderPageLoad(
    _ReaderPageLoadTask task,
    String pageId,
    PageModel? value,
  ) {
    if (identical(_readerPageLoadsInFlight[pageId], task)) {
      _readerPageLoadsInFlight.remove(pageId);
    }
    task.complete(_disposed ? null : value);
  }

  Future<void> _driveReaderPageLoad(
    _ReaderPageLoadTask task,
    int index,
    String pageId,
  ) async {
    // Yield once so callers (including widget initState/build scheduling)
    // never run synchronous repository I/O inside a build phase.
    await Future<void>.value();
    if (_disposed) {
      _finishReaderPageLoad(task, pageId, null);
      return;
    }
    if (!task.hasActiveWaiter) {
      _debugReaderCancelledLoads++;
      _finishReaderPageLoad(task, pageId, null);
      return;
    }
    final cached = peekReaderPage(index);
    if (cached != null && cached.id == pageId) {
      if (_isScrollReaderActive) _applyReaderWindowAssets(extraIndex: index);
      _finishReaderPageLoad(task, pageId, cached);
      return;
    }
    var targetIndex = index;
    if (targetIndex < 0 ||
        targetIndex >= _pages.length ||
        _pages[targetIndex].id != pageId) {
      targetIndex = _pages.indexWhere((page) => page.id == pageId);
      if (targetIndex < 0) {
        _finishReaderPageLoad(task, pageId, null);
        return;
      }
    }
    _debugReaderPageLoads++;
    PageModel? result;
    try {
      final loaded = await repository.getPageAsync(documentId, pageId: pageId);
      if (_disposed) {
        _finishReaderPageLoad(task, pageId, null);
        return;
      }
      if (targetIndex >= _pages.length || _pages[targetIndex].id != pageId) {
        targetIndex = _pages.indexWhere((page) => page.id == pageId);
        if (targetIndex < 0) {
          _finishReaderPageLoad(task, pageId, null);
          return;
        }
      }
      final normalized = _normalizedIndex(loaded, targetIndex);
      _cachePage(normalized);
      result = normalized;
    } catch (_) {
      result = null;
    }
    if (result != null && _isScrollReaderActive) {
      _applyReaderWindowAssets(extraIndex: targetIndex);
    }
    _finishReaderPageLoad(task, pageId, result);
  }

  /// Records a lightweight scroll-anchor candidate without notifying or
  /// persisting. View controllers call this as the anchor moves so an
  /// outgoing flush/dispose can commit the current reading page before a tab
  /// switch or close.
  void noteReaderScrollAnchor(int index) {
    if (!_isScrollReaderActive) return;
    if (index < 0 || index >= _pages.length) return;
    _readerScrollAnchorCandidatePageId = _pages[index].id;
  }

  bool syncReaderScrollPage(int index, {bool notify = true}) {
    if (!_isScrollReaderActive) return false;
    if (index < 0 || index >= _pages.length) return false;
    if (_saveStatus == SaveStatus.failed) return false;
    _readerAnchorGeneration++;
    final token = _readerAnchorGeneration;
    final model = peekReaderPage(index);
    if (model == null) {
      final pageId = _pages[index].id;
      unawaited(_loadReaderScrollAnchorModel(index, pageId, token));
      return false;
    }
    return _applyReaderScrollAnchor(index, model, token, notify: notify);
  }

  Future<void> _loadReaderScrollAnchorModel(
    int index,
    String pageId,
    int token,
  ) async {
    final model = await loadReaderPageModel(
      index,
      shouldLoad: () =>
          _isScrollReaderActive &&
          token == _readerAnchorGeneration &&
          _saveStatus != SaveStatus.failed,
    );
    if (model == null || _disposed) return;
    if (token != _readerAnchorGeneration) return;
    if (_saveStatus == SaveStatus.failed) return;
    if (!_isScrollReaderActive) return;
    if (index < 0 ||
        index >= _pages.length ||
        _pages[index].id != pageId ||
        model.id != pageId) {
      return;
    }
    _applyReaderScrollAnchor(index, model, token, notify: true);
  }

  bool _applyReaderScrollAnchor(
    int index,
    PageModel model,
    int token, {
    bool notify = true,
  }) {
    if (_disposed || token != _readerAnchorGeneration) return false;
    if (_saveStatus == SaveStatus.failed) return false;
    if (!_isScrollReaderActive) return false;
    if (index < 0 || index >= _pages.length) return false;
    if (_pages[index].id != model.id) return false;
    final normalized = _normalizedIndex(model, index);
    _readerScrollAnchorCandidatePageId = _pages[index].id;
    final alreadyCurrent =
        _pageIndex == index &&
        _page?.id == normalized.id &&
        identical(_page, normalized);
    if (alreadyCurrent) {
      var changed = false;
      if (_selectedIds.isNotEmpty) {
        _selectedIds.clear();
        changed = true;
      }
      if (_additiveSelection) {
        _additiveSelection = false;
        changed = true;
      }
      if (_hasTextSelectionState()) {
        _clearTextSelectionState();
        changed = true;
      }
      _resetTransformState();
      _resetEraseState();
      if (changed && notify) _notify();
      return true;
    }
    _page = normalized;
    _pageIndex = index;
    _cachePage(normalized);
    final previousActive = _activeLayerId;
    if (previousActive == null || normalized.layerById(previousActive) == null) {
      _activeLayerId =
          normalized.layers.isEmpty ? null : normalized.layers.first.id;
    }
    _selectedIds.clear();
    _additiveSelection = false;
    _clearTextSelectionState();
    _resetTransformState();
    _resetEraseState();
    if (notify) _scheduleReaderData();
    _persistReadingPositionBestEffort();
    if (notify) {
      _lastPageChangeWasScrollAnchor = true;
      try {
        _notify();
      } finally {
        _lastPageChangeWasScrollAnchor = false;
      }
    }
    return true;
  }

  void updateReaderWindow(
    Iterable<int> pageIndexes, {
    required int anchorIndex,
  }) {
    if (!_isScrollReaderActive || _pages.isEmpty) return;
    final sanitized = <int>{};
    for (final index in pageIndexes) {
      if (index >= 0 && index < _pages.length) sanitized.add(index);
    }
    if (sanitized.isEmpty) {
      final fallback = anchorIndex.clamp(0, _pages.length - 1).toInt();
      sanitized.add(fallback);
    }
    final ordered = sanitized.toList()..sort();
    final safeAnchor = anchorIndex.clamp(0, _pages.length - 1).toInt();
    if (listEquals(ordered, _scrollWindow) &&
        safeAnchor == _scrollAnchorIndex) {
      return;
    }
    _scrollWindow
      ..clear()
      ..addAll(ordered);
    _scrollAnchorIndex = safeAnchor;
    _debugReaderWindowUpdates++;
    final generation = ++_readerWindowGeneration;
    for (final index in ordered) {
      if (peekReaderPage(index) != null) continue;
      unawaited(_loadReaderWindowPageModel(index, generation));
    }
    _applyReaderWindowAssets();
    _scheduleScrollVectors();
  }

  Future<void> _loadReaderWindowPageModel(
    int index,
    int windowGeneration,
  ) async {
    if (_disposed || index < 0 || index >= _pages.length) return;
    final pageId = _pages[index].id;
    final model = await loadReaderPageModel(
      index,
      shouldLoad: () =>
          _isScrollReaderActive &&
          windowGeneration == _readerWindowGeneration &&
          index >= 0 &&
          index < _pages.length &&
          _pages[index].id == pageId &&
          _scrollWindow.contains(index),
    );
    if (model == null || _disposed) return;
    if (windowGeneration != _readerWindowGeneration) return;
    if (!_isScrollReaderActive) return;
    if (!_scrollWindow.contains(index)) return;
    if (index >= _pages.length || _pages[index].id != pageId) return;
    _applyReaderWindowAssets();
  }

  void _clampScrollWindowToPages() {
    if (_pages.isEmpty) {
      _scrollWindow.clear();
      _scrollAnchorIndex = 0;
      return;
    }
    _scrollWindow.removeWhere((index) => index >= _pages.length);
    _scrollAnchorIndex = _scrollAnchorIndex.clamp(0, _pages.length - 1).toInt();
  }

  void _applyReaderWindowAssets({int? extraIndex}) {
    if (!_isScrollReaderActive) return;
    final indices = <int>{..._scrollWindow};
    if (extraIndex != null) indices.add(extraIndex);
    indices.add(_scrollAnchorIndex);
    if (_page != null) indices.add(_pageIndex);
    final ids = <String>{};
    for (final index in indices) {
      if (index < 0 || index >= _pages.length) continue;
      final model = peekReaderPage(index);
      if (model == null) continue;
      ids.addAll(_assetIdsFor(model));
    }
    assetCache.retain(ids);
    if (ids.isNotEmpty) unawaited(assetCache.loadMany(ids));
  }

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

  void _scheduleScrollVectors() {
    if (!_isScrollReaderActive) return;
    if (!repository.supportsNativeRgbaRender) {
      _scrollRasters.retain(const {});
      return;
    }
    final desired = _desiredScrollVectorPages();
    final desiredIds = {for (final entry in desired) entry.pageId};
    _scrollRasters.retain(desiredIds);
    if (_scrollWindow.isEmpty || _scrollVectorInFlight) return;
    final missing = <({String pageId, int sourceIndex})>[];
    final seenSource = <int>{};
    for (final entry in desired) {
      if (_scrollRasters[entry.pageId] != null) continue;
      if (_scrollRasters.isUnavailable(entry.pageId)) continue;
      if (_scrollRasters.isPending(entry.pageId)) continue;
      if (!seenSource.add(entry.sourceIndex)) continue;
      missing.add(entry);
      if (missing.length >= maxVectorBatchPages) break;
    }
    if (missing.isEmpty) return;
    final generation = _scrollVectorGeneration;
    final requestId = ++_scrollVectorRequestId;
    _scrollVectorInFlight = true;
    _debugReaderVectorBatchRequests++;
    unawaited(_runScrollRasterBatch(missing, generation, requestId));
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
  void retainSpreadPages(List<PageModel> visiblePages) {
    if (_disposed || visiblePages.isEmpty) return;
    final visibleIds = <String>{for (final p in visiblePages) p.id};
    final assetIds = <String>{};
    for (final p in visiblePages) {
      assetIds.addAll(_assetIdsFor(p));
    }
    if (assetIds.isNotEmpty) {
      assetCache.retain(assetIds);
      unawaited(assetCache.loadMany(assetIds));
    }
    if (!_meta.isBook) return;
    _scrollRasters.retain(visibleIds);
    final book = _meta.book;
    final canNativeRgba =
        repository.supportsNativeRgbaRender && !(book?.encrypted ?? false);
    if (!canNativeRgba) return;
    for (final page in visiblePages) {
      if (page.isNotePage) continue;
      final sourceIndex = page.sourceIndex;
      if (sourceIndex == null) continue;
      if (_scrollRasters[page.id] != null || _rasters[page.id] != null) {
        continue;
      }
      final scale = _baseRasterScaleFor(page.width, page.height);
      unawaited(
        _scrollRasters
            .load(page.id, () async {
              final rendered = await repository.renderBookPageRgba(
                documentId,
                sourceIndex,
                scale: scale,
              );
              if (rendered == null) return null;
              final image = await decodeRgbaImage(
                rendered.pixels,
                rendered.width,
                rendered.height,
              );
              return BookRasterCache.wrap(
                image,
                ui.Size(page.width, page.height),
                scale,
              );
            })
            .then((loaded) {
              if (!_disposed && loaded != null) _notify();
            })
            .catchError((_) {}),
      );
    }
  }

  List<BookLink> readerLinksForDocumentPage(int index) {
    if (_disposed || index < 0 || index >= _pages.length) return const [];
    final summary = _pages[index];
    if (summary.isNotePage) return const [];
    final sourceIndex = summary.sourceIndex;
    if (sourceIndex == null) return const [];
    return _readerPageCache[sourceIndex]?.links ?? const [];
  }

  /// Cached text lines for the book source page at [documentIndex], if its
  /// reader data has already been loaded. Note pages, out-of-range indexes and
  /// unavailable data return an empty list. Promotes the cached entry in the
  /// bounded reader-data LRU.
  List<PageTextLine> readerTextLinesForDocumentPage(int documentIndex) {
    if (_disposed || !_meta.isBook) return const [];
    if (documentIndex < 0 || documentIndex >= _pages.length) return const [];
    final summary = _pages[documentIndex];
    if (summary.isNotePage) return const [];
    final sourceIndex = summary.sourceIndex;
    if (sourceIndex == null || sourceIndex < 0) return const [];
    final book = _meta.book;
    if (book != null && sourceIndex >= book.pageCount) return const [];
    return _cachedReaderPage(sourceIndex)?.lines ?? const [];
  }

  /// Ensures the text lines for the book source page at [documentIndex] are
  /// loaded, fetching a single source page once and deduplicating concurrent
  /// callers. Failures and unavailable books resolve to an empty list without
  /// throwing. Read-only safe: never writes files or settings.
  Future<List<PageTextLine>> ensureReaderTextLinesForPageIndex(
    int documentIndex,
  ) {
    if (_disposed || !_meta.isBook) return Future.value(const []);
    if (documentIndex < 0 || documentIndex >= _pages.length) {
      return Future.value(const []);
    }
    final summary = _pages[documentIndex];
    if (summary.isNotePage) return Future.value(const []);
    final sourceIndex = summary.sourceIndex;
    if (sourceIndex == null || sourceIndex < 0) return Future.value(const []);
    final book = _meta.book;
    if (book != null && sourceIndex >= book.pageCount) {
      return Future.value(const []);
    }
    final cached = _cachedReaderPage(sourceIndex);
    if (cached != null) return Future.value(cached.lines);
    if (_readerDataUnavailable ||
        _readerDataFailedIndexes.contains(sourceIndex)) {
      return Future.value(const []);
    }
    final generation = _readerDataGeneration;
    // Reuse an in-flight current-page batch when it already includes this
    // source page instead of issuing a duplicate reader-data request.
    final pendingCurrent = _readerDataCurrentFuture;
    if (pendingCurrent != null &&
        _readerDataPendingIndexes.contains(sourceIndex)) {
      final pageId = summary.id;
      return pendingCurrent.then<List<PageTextLine>>((_) {
        if (_disposed ||
            generation != _readerDataGeneration ||
            !_meta.isBook ||
            documentIndex < 0 ||
            documentIndex >= _pages.length ||
            _pages[documentIndex].id != pageId) {
          return const [];
        }
        return _cachedReaderPage(sourceIndex)?.lines ?? const [];
      }).catchError((_) => const <PageTextLine>[]);
    }
    final existing = _readerTextLoadsInFlight[sourceIndex];
    if (existing != null && existing.generation == generation) {
      return existing.future;
    }
    late final _ReaderTextLoadEntry entry;
    final future = _fetchReaderTextLines(
      sourceIndex,
      generation,
    ).whenComplete(() {
      if (identical(_readerTextLoadsInFlight[sourceIndex], entry)) {
        _readerTextLoadsInFlight.remove(sourceIndex);
      }
    });
    entry = _ReaderTextLoadEntry(generation: generation, future: future);
    _readerTextLoadsInFlight[sourceIndex] = entry;
    return future;
  }

  Future<List<PageTextLine>> _fetchReaderTextLines(
    int sourceIndex,
    int generation,
  ) async {
    try {
      final batch = await repository.getBookPageReaderData(
        documentId,
        [sourceIndex],
      );
      if (_disposed || generation != _readerDataGeneration) return const [];
      final pageData = batch.pageAt(sourceIndex);
      if (pageData != null) {
        _readerDataFailedIndexes.remove(sourceIndex);
        _readerPageErrors.remove(sourceIndex);
        _cacheReaderPage(pageData);
        return pageData.lines;
      }
      final failure = batch.failureFor(sourceIndex);
      final code = failure == null || failure.error.isEmpty
          ? 'page_reader_failed'
          : failure.error;
      _readerDataFailedIndexes.add(sourceIndex);
      _readerPageErrors[sourceIndex] = code;
      _readerPageCache.remove(sourceIndex);
      return const [];
    } catch (error) {
      if (_disposed || generation != _readerDataGeneration) return const [];
      if (error is MeowoException && error.code == 'vector_unavailable') {
        _markReaderDataUnavailable();
        return const [];
      }
      _readerDataFailedIndexes.add(sourceIndex);
      _readerPageErrors[sourceIndex] = _errorCode(error);
      _readerPageCache.remove(sourceIndex);
      return const [];
    }
  }

  void _markReaderDataUnavailable() {
    _readerDataUnavailable = true;
    _readerDataGeneration++;
    _readerDataCurrentPageId = _page?.id;
    _readerDataCurrentFuture = null;
    _readerDataPendingIndexes = {};
    _readerPageCache.clear();
    _readerDataFailedIndexes.clear();
    _readerPageErrors.clear();
    _textLayerLoading = false;
    _clearTextSelectionState();
    _notify();
  }

  int _navigationGeneration = 0;

  Future<bool> _navigateToPageIndex(int index) async {
    if (_disposed || index < 0 || index >= _pages.length) return false;
    if (index == _pageIndex) return _page != null;
    final navGen = ++_navigationGeneration;
    _commitLiveGestures();
    final saved = await flush();
    if (!saved || _disposed || navGen != _navigationGeneration) return false;
    if (index < 0 || index >= _pages.length) return false;
    try {
      _setPageModelFromSource(index);
    } catch (error) {
      _notice('page_load_failed');
      return false;
    }
    _persistReadingPositionBestEffort();
    _notify();
    return true;
  }

  Future<bool> goToPage(int index) => _navigateToPageIndex(index);

  /// Records a jump origin page index so the user can return with [jumpBack].
  void recordJumpOrigin(int fromIndex) {
    if (_disposed || fromIndex < 0 || fromIndex >= _pages.length) return;
    if (_jumpBackStack.isNotEmpty && _jumpBackStack.last == fromIndex) return;
    _jumpBackStack.add(fromIndex);
    while (_jumpBackStack.length > _maxJumpBackEntries) {
      _jumpBackStack.removeAt(0);
    }
    _notify();
  }

  /// Jumps to [index] while recording the current page on the jump-back stack
  /// when navigating away from the current page.
  Future<bool> jumpToPage(int index) async {
    if (_disposed || index < 0 || index >= _pages.length) return false;
    final origin = _pageIndex;
    if (index == origin) return _page != null;
    final ok = await _navigateToPageIndex(index);
    if (ok && !_disposed && origin != _pageIndex) {
      recordJumpOrigin(origin);
    }
    return ok;
  }

  /// Navigates back to the most recent jump origin without pushing onto the
  /// stack again. Restores the entry if navigation fails (e.g. save failure).
  Future<bool> jumpBack() async {
    if (_disposed || _jumpBackStack.isEmpty) return false;
    final target = _jumpBackStack.removeLast();
    if (target < 0 || target >= _pages.length) {
      _notify();
      return false;
    }
    if (target == _pageIndex) {
      _notify();
      return true;
    }
    final ok = await _navigateToPageIndex(target);
    if (!ok && !_disposed) {
      _jumpBackStack.add(target);
      _notify();
      return false;
    }
    _notify();
    return ok;
  }

  void _pruneJumpBackStack() {
    _jumpBackStack.removeWhere((i) => i < 0 || i >= _pages.length);
  }

  Future<bool> turnPage(int delta) async => goToPage(_pageIndex + delta);

  // ---------------------------------------------------------------------------
  // Book reader resources, search, text selection and bookmarks
  // ---------------------------------------------------------------------------

  String _errorCode(Object error) =>
      error is MeowoException ? error.code : error.toString();

  int? _sourceToDocumentIndex(int? sourceIndex) {
    if (sourceIndex == null) return null;
    for (var i = 0; i < _pages.length; i++) {
      final page = _pages[i];
      if (!page.isNotePage && page.sourceIndex == sourceIndex) return i;
    }
    return null;
  }

  Future<bool> goToSourcePage(int sourceIndex) async {
    if (_disposed || !_meta.isBook || sourceIndex < 0) return false;
    final index = _sourceToDocumentIndex(sourceIndex);
    if (index == null) return false;
    return _navigateToPageIndex(index);
  }

  Future<bool> goToBookLink(BookLink link) async {
    if (_disposed || !_meta.isBook || link.external) return false;
    final sourceIndex = link.pageIndex;
    if (sourceIndex == null || sourceIndex < 0) return false;
    final targetIndex = _sourceToDocumentIndex(sourceIndex);
    if (targetIndex == null) return false;
    return jumpToPage(targetIndex);
  }

  BookPageReaderData? _cachedReaderPage(int index) {
    final data = _readerPageCache.remove(index);
    if (data == null) return null;
    _readerPageCache[index] = data;
    return data;
  }

  void _cacheReaderPage(BookPageReaderData data) {
    _readerPageCache.remove(data.index);
    _readerPageCache[data.index] = data;
    final protected = currentSourceIndex;
    while (_readerPageCache.length > _maxCachedReaderPages) {
      int? victim;
      for (final key in _readerPageCache.keys) {
        if (key != protected) {
          victim = key;
          break;
        }
      }
      if (victim == null) break;
      _readerPageCache.remove(victim);
    }
  }

  void _invalidateReaderData() {
    _readerDataGeneration++;
    _readerDataCurrentPageId = _page?.id;
    _readerDataCurrentFuture = null;
    _readerDataPendingIndexes = {};
    _textLayerLoading = false;
  }

  Future<void> loadCurrentPageReaderData() {
    if (_disposed) return Future.value();
    final sourceIndex = currentSourceIndex;
    if (sourceIndex == null || _readerDataUnavailable) return Future.value();
    if (_readerPageCache.containsKey(sourceIndex) ||
        _readerDataFailedIndexes.contains(sourceIndex)) {
      return Future.value();
    }
    final pageId = _page?.id;
    if (_readerDataCurrentPageId == pageId &&
        _readerDataCurrentFuture != null &&
        _readerDataPendingIndexes.contains(sourceIndex)) {
      return _readerDataCurrentFuture!;
    }
    final wasLoading = _textLayerLoading;
    final future = _scheduleReaderData();
    if (_textLayerLoading != wasLoading) _notify();
    return future;
  }

  Future<void> _scheduleReaderData() {
    if (_disposed) return Future.value();
    final page = _page;
    final sourceIndex = currentSourceIndex;
    final book = _meta.book;
    if (page == null ||
        !_meta.isBook ||
        book == null ||
        !book.supportsVector ||
        sourceIndex == null) {
      _invalidateReaderData();
      return Future.value();
    }
    if (_readerInfo != null && !_readerInfo!.available) {
      _readerDataUnavailable = true;
    }
    if (_readerDataUnavailable) {
      _invalidateReaderData();
      return Future.value();
    }
    final currentCached = _readerPageCache.containsKey(sourceIndex);
    if (currentCached) {
      // Keep the current source page at the most-recent LRU position so a
      // neighbor prefetch cannot evict it.
      _cachedReaderPage(sourceIndex);
    }
    if (_readerDataCurrentPageId == page.id &&
        _readerDataCurrentFuture != null) {
      final pendingCurrent = _readerDataPendingIndexes.contains(sourceIndex);
      final failedCurrent = _readerDataFailedIndexes.contains(sourceIndex);
      if (currentCached || pendingCurrent || failedCurrent) {
        return _readerDataCurrentFuture!;
      }
    }
    final generation = ++_readerDataGeneration;
    _readerDataCurrentPageId = page.id;
    final requested = <int>[];
    final pageCount = book.pageCount;
    for (var i = sourceIndex - 1; i <= sourceIndex + 1; i++) {
      if (i < 0 || i >= pageCount) continue;
      if (_readerPageCache.containsKey(i) ||
          _readerDataFailedIndexes.contains(i)) {
        continue;
      }
      requested.add(i);
    }
    requested.sort();
    if (requested.isEmpty) {
      _textLayerLoading = false;
      _readerDataPendingIndexes = {};
      final done = Future<void>.value();
      _readerDataCurrentFuture = done;
      return done;
    }
    final requestSet = requested.toSet();
    _readerDataPendingIndexes = Set<int>.of(requestSet);
    _textLayerLoading =
        !_readerPageCache.containsKey(sourceIndex) &&
        requestSet.contains(sourceIndex);
    late final Future<void> future;
    future = _loadReaderDataBatch(
      generation,
      requested,
      requestSet,
    ).whenComplete(() {
      if (_disposed || generation != _readerDataGeneration) return;
      if (identical(_readerDataCurrentFuture, future)) {
        _readerDataPendingIndexes = {};
        final wasLoading = _textLayerLoading;
        _textLayerLoading = false;
        if (wasLoading) _notify();
      }
    });
    _readerDataCurrentFuture = future;
    return future;
  }

  Future<void> _loadReaderDataBatch(
    int generation,
    List<int> requested,
    Set<int> requestSet,
  ) async {
    try {
      final batch = await repository.getBookPageReaderData(documentId, requested);
      if (_disposed || generation != _readerDataGeneration) return;
      final received = <int>{};
      for (final pageData in batch.pages) {
        if (!requestSet.contains(pageData.index)) continue;
        _readerDataFailedIndexes.remove(pageData.index);
        _readerPageErrors.remove(pageData.index);
        _cacheReaderPage(pageData);
        received.add(pageData.index);
      }
      for (final failure in batch.failures) {
        if (!requestSet.contains(failure.index)) continue;
        _readerDataFailedIndexes.add(failure.index);
        _readerPageErrors[failure.index] = failure.error.isEmpty
            ? 'page_reader_failed'
            : failure.error;
        _readerPageCache.remove(failure.index);
        received.remove(failure.index);
      }
      for (final index in requested) {
        if (received.contains(index) || batch.failureFor(index) != null) continue;
        _readerDataFailedIndexes.add(index);
        _readerPageErrors[index] = 'page_reader_failed';
      }
    } catch (error) {
      if (_disposed || generation != _readerDataGeneration) return;
      if (error is MeowoException && error.code == 'vector_unavailable') {
        _markReaderDataUnavailable();
      } else {
        final code = _errorCode(error);
        for (final index in requested) {
          _readerDataFailedIndexes.add(index);
          _readerPageErrors[index] = code;
        }
      }
    }
  }

  Future<BookReaderInfo?> loadReaderInfo({bool refresh = false}) {
    if (_disposed) return Future.value(null);
    if (!_meta.isBook) return Future.value(_readerInfo);
    if (!refresh) {
      if (_readerInfo != null) return Future.value(_readerInfo);
      final inFlight = _readerInfoInFlight;
      if (inFlight != null) return inFlight;
    }
    final generation = ++_readerInfoGeneration;
    _readerLabelIndex = ReaderPageLabelIndex.empty;
    _readerInfoLoading = true;
    _readerInfoError = null;
    late final Future<BookReaderInfo?> future;
    future = _fetchReaderInfo(generation)
        .then((_) {
          if (_disposed || generation != _readerInfoGeneration) return null;
          return _readerInfo;
        })
        .whenComplete(() {
          if (_disposed || generation != _readerInfoGeneration) return;
          _readerInfoLoading = false;
          if (identical(_readerInfoInFlight, future)) {
            _readerInfoInFlight = null;
          }
          _notify();
        });
    _readerInfoInFlight = future;
    _notify();
    return future;
  }

  Future<void> _fetchReaderInfo(int generation) async {
    try {
      final info = await repository.getBookReaderInfo(documentId);
      if (_disposed || generation != _readerInfoGeneration) return;
      final wasUnavailable = _readerDataUnavailable;
      _readerInfo = info;
      _readerLabelIndex = info.available
          ? ReaderPageLabelIndex.fromInfo(info)
          : ReaderPageLabelIndex.empty;
      _readerInfoError = null;
      _readerDataUnavailable = !info.available;
      if (!info.available) {
        _readerDataGeneration++;
        _readerDataCurrentPageId = _page?.id;
        _readerDataCurrentFuture = null;
        _readerDataPendingIndexes = {};
        _readerPageCache.clear();
        _readerDataFailedIndexes.clear();
        _readerPageErrors.clear();
        _textLayerLoading = false;
        _clearTextSelectionState();
      } else if (wasUnavailable) {
        _readerDataGeneration++;
        _readerDataCurrentPageId = null;
        _readerDataCurrentFuture = null;
        _readerDataPendingIndexes = {};
        _readerPageCache.clear();
        _readerDataFailedIndexes.clear();
        _readerPageErrors.clear();
        _textLayerLoading = false;
        unawaited(_scheduleReaderData());
      }
    } catch (error) {
      if (_disposed || generation != _readerInfoGeneration) return;
      _readerInfoError = _errorCode(error);
      _readerLabelIndex = ReaderPageLabelIndex.empty;
    }
  }

  void _clearBookSearchFields() {
    _bookSearchQuery = '';
    _bookSearchStatus = BookSearchStatus.idle;
    _bookSearchResult = null;
    _bookSearchError = null;
    _activeSearchMatchIndex = -1;
  }

  Future<void> searchInBook(String query) async {
    if (_disposed) return;
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      _bookSearchGeneration++;
      final hadState =
          _bookSearchStatus != BookSearchStatus.idle ||
          _bookSearchQuery.isNotEmpty ||
          _bookSearchResult != null ||
          _bookSearchError != null ||
          _activeSearchMatchIndex != -1;
      _clearBookSearchFields();
      if (hadState) _notify();
      return;
    }
    if (!_meta.isBook) {
      _bookSearchGeneration++;
      _bookSearchQuery = trimmed;
      _bookSearchStatus = BookSearchStatus.error;
      _bookSearchResult = null;
      _bookSearchError = 'not_a_book';
      _activeSearchMatchIndex = -1;
      _notify();
      return;
    }
    final generation = ++_bookSearchGeneration;
    _bookSearchQuery = trimmed;
    _bookSearchStatus = BookSearchStatus.loading;
    _bookSearchResult = null;
    _bookSearchError = null;
    _activeSearchMatchIndex = -1;
    _notify();
    try {
      final result = await repository.searchBookText(documentId, trimmed);
      if (_disposed || generation != _bookSearchGeneration) return;
      _bookSearchResult = result;
      _bookSearchStatus = BookSearchStatus.ready;
      _bookSearchError = null;
      _activeSearchMatchIndex = -1;
      _notify();
    } catch (error) {
      if (_disposed || generation != _bookSearchGeneration) return;
      _bookSearchResult = null;
      _bookSearchStatus = BookSearchStatus.error;
      _bookSearchError = _errorCode(error);
      _activeSearchMatchIndex = -1;
      _notify();
    }
  }

  void clearBookSearch() {
    if (_disposed) return;
    _bookSearchGeneration++;
    final hadState =
        _bookSearchStatus != BookSearchStatus.idle ||
        _bookSearchQuery.isNotEmpty ||
        _bookSearchResult != null ||
        _bookSearchError != null ||
        _activeSearchMatchIndex != -1;
    _clearBookSearchFields();
    if (hadState) _notify();
  }

  Future<bool> goToSearchMatch(int index) async {
    if (_disposed) return false;
    final result = _bookSearchResult;
    if (result == null || index < 0 || index >= result.matches.length) {
      return false;
    }
    if (!_meta.isBook) return false;
    final searchGen = _bookSearchGeneration;
    final match = result.matches[index];
    final documentIndex = _sourceToDocumentIndex(match.pageIndex);
    if (documentIndex == null) return false;
    final origin = _pageIndex;
    final navigated = await _navigateToPageIndex(documentIndex);
    if (!navigated ||
        _disposed ||
        searchGen != _bookSearchGeneration ||
        !identical(_bookSearchResult, result)) {
      return false;
    }
    if (origin != documentIndex) {
      recordJumpOrigin(origin);
    }
    _searchNavigationGeneration++;
    _activeSearchMatchIndex = index;
    _notify();
    return true;
  }

  Future<bool> nextSearchMatch({bool forward = true}) async {
    if (_disposed) return false;
    final result = _bookSearchResult;
    if (result == null ||
        result.matches.isEmpty ||
        _bookSearchStatus != BookSearchStatus.ready) {
      return false;
    }
    final count = result.matches.length;
    final current = _activeSearchMatchIndex;
    final int next;
    if (current < 0 || current >= count) {
      next = forward ? 0 : count - 1;
    } else {
      next = (current + (forward ? 1 : -1) + count) % count;
    }
    return goToSearchMatch(next);
  }

  List<ReaderTextGlyph> _flatCharsForCurrentLines() {
    final lines = currentTextLines;
    if (identical(_flatTextLines, lines)) return _flatTextChars;
    final flat = flattenReaderTextLines(lines);
    _flatTextLines = lines;
    _flatTextChars = flat;
    return flat;
  }

  int? _hitTestTextIndex(ui.Offset pagePoint) =>
      hitTestReaderTextGlyphs(_flatCharsForCurrentLines(), pagePoint);

  bool _hasTextSelectionState() =>
      _textAnchorIndex != null && _textFocusIndex != null;

  void _clearTextSelectionState() {
    _textAnchorIndex = null;
    _textFocusIndex = null;
    _textAnchorPoint = null;
    _textFocusPoint = null;
  }

  bool beginTextSelection(ui.Offset pagePoint) {
    if (_disposed) return false;
    final index = _hitTestTextIndex(pagePoint);
    if (index == null) {
      final hadSelection = _hasTextSelectionState();
      _clearTextSelectionState();
      if (hadSelection) _notify();
      return false;
    }
    _textAnchorIndex = index;
    _textFocusIndex = index;
    _textAnchorPoint = pagePoint;
    _textFocusPoint = pagePoint;
    _notify();
    return true;
  }

  bool extendTextSelection(ui.Offset pagePoint) {
    if (_disposed) return false;
    if (!_hasTextSelectionState()) return beginTextSelection(pagePoint);
    final flat = _flatCharsForCurrentLines();
    final exactIndex = hitTestReaderTextGlyphs(flat, pagePoint);
    final index = exactIndex ?? nearestReaderTextGlyph(flat, pagePoint);
    if (index == null) return false;
    final nextPoint = exactIndex != null ? pagePoint : flat[index].char.quad.lr;
    final changed = index != _textFocusIndex || nextPoint != _textFocusPoint;
    _textFocusIndex = index;
    _textFocusPoint = nextPoint;
    if (changed) _notifyCanvasOnly();
    return true;
  }

  bool selectWordAt(ui.Offset pagePoint) {
    if (_disposed) return false;
    final flat = _flatCharsForCurrentLines();
    final index = _hitTestTextIndex(pagePoint);
    if (index == null) {
      final hadSelection = _hasTextSelectionState();
      _clearTextSelectionState();
      if (hadSelection) _notify();
      return false;
    }
    final hit = flat[index];
    if (hit.char.c.trim().isEmpty) {
      _textAnchorIndex = index;
      _textFocusIndex = index;
      _textAnchorPoint = hit.char.quad.ll;
      _textFocusPoint = hit.char.quad.lr;
    } else {
      var start = index;
      var end = index;
      while (start > 0 &&
          flat[start - 1].lineIndex == hit.lineIndex &&
          flat[start - 1].char.c.trim().isNotEmpty) {
        start--;
      }
      while (end + 1 < flat.length &&
          flat[end + 1].lineIndex == hit.lineIndex &&
          flat[end + 1].char.c.trim().isNotEmpty) {
        end++;
      }
      _textAnchorIndex = start;
      _textFocusIndex = end;
      _textAnchorPoint = flat[start].char.quad.ll;
      _textFocusPoint = flat[end].char.quad.lr;
    }
    _notify();
    return true;
  }

  /// Moves the logical start or end handle to [pagePoint] while preserving
  /// the opposite normalized endpoint. Falls back to the nearest glyph within
  /// a generous radius so dragging across line gaps stays fluid.
  bool setSelectionHandle({required bool start, required ui.Offset pagePoint}) {
    if (_disposed || !_hasTextSelectionState()) return false;
    final flat = _flatCharsForCurrentLines();
    final exactIndex = hitTestReaderTextGlyphs(flat, pagePoint);
    final index = exactIndex ?? nearestReaderTextGlyph(flat, pagePoint);
    if (index == null) return false;
    final oldStartIndex = math.min(_textAnchorIndex!, _textFocusIndex!);
    final oldEndIndex = math.max(_textAnchorIndex!, _textFocusIndex!);
    final oldStartPoint = selectionStart!;
    final oldEndPoint = selectionEnd!;
    if (start) {
      _textAnchorIndex = index;
      _textFocusIndex = oldEndIndex;
      _textAnchorPoint =
          exactIndex != null ? pagePoint : flat[index].char.quad.ll;
      _textFocusPoint = oldEndPoint;
    } else {
      _textAnchorIndex = oldStartIndex;
      _textFocusIndex = index;
      _textAnchorPoint = oldStartPoint;
      _textFocusPoint =
          exactIndex != null ? pagePoint : flat[index].char.quad.lr;
    }
    _notify();
    return true;
  }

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
  bool highlightSelectedText({ui.Color? color, bool clearSelection = false}) {
    if (!_requireWritable()) return false;
    if (!hasTextSelection) return false;
    final page = _page;
    final layer = _editableLayer();
    if (page == null || layer == null) return false;
    final flat = _flatCharsForCurrentLines();
    if (flat.isEmpty) return false;
    var start = _textAnchorIndex!;
    var end = _textFocusIndex!;
    if (start > end) {
      final tmp = start;
      start = end;
      end = tmp;
    }
    // Group selected glyphs by lineIndex to emit one clean highlighter band per line.
    final byLine = <int, List<TextQuad>>{};
    for (var i = start; i <= end; i++) {
      final glyph = flat[i];
      if (glyph.char.c.trim().isEmpty && i != start && i != end) {
        // Still include interior spaces so the highlight band stays continuous.
      }
      byLine.putIfAbsent(glyph.lineIndex, () => <TextQuad>[]).add(glyph.char.quad);
    }
    final strokes = <StrokeElement>[];
    final strokeColor = color ?? _highlighterColor;
    final lineIndexes = byLine.keys.toList()..sort();
    for (final lineIndex in lineIndexes) {
      final quads = byLine[lineIndex]!;
      if (quads.isEmpty) continue;
      var minX = double.infinity;
      var maxX = -double.infinity;
      var minY = double.infinity;
      var maxY = -double.infinity;
      for (final q in quads) {
        final b = q.bounds;
        if (!b.left.isFinite || !b.top.isFinite || !b.right.isFinite || !b.bottom.isFinite) {
          continue;
        }
        if (b.left < minX) minX = b.left;
        if (b.right > maxX) maxX = b.right;
        if (b.top < minY) minY = b.top;
        if (b.bottom > maxY) maxY = b.bottom;
      }
      if (!minX.isFinite || !maxX.isFinite || !minY.isFinite || !maxY.isFinite) {
        continue;
      }
      final midY = (minY + maxY) * 0.5;
      final height = (maxY - minY).clamp(8.0, 48.0).toDouble();
      final x0 = minX;
      final x1 = maxX > minX + 1.0 ? maxX : minX + 1.0;
      strokes.add(
        StrokeElement(
          id: IdGenerator.next(),
          color: strokeColor,
          width: height,
          opacity: 1,
          highlighter: true,
          points: [
            StrokePoint(ui.Offset(x0, midY), 1.0),
            StrokePoint(ui.Offset(x1, midY), 1.0),
          ],
        ),
      );
    }
    if (strokes.isEmpty) return false;
    final newLayer = layer.copyWith(elements: [...layer.elements, ...strokes]);
    if (clearSelection) {
      _clearTextSelectionState();
    }
    _applyPageChange(
      page.copyWith(
        layers: [for (final l in page.layers) l.id == layer.id ? newLayer : l],
      ),
      label: 'highlight',
    );
    return true;
  }

  /// Creates a Markdown blockquote [TextElement] from the active PDF/book text
  /// selection, positioned neatly beside the selection within page bounds.
  /// Appends a formatted Markdown quote box onto the active page (used for
  /// cross-pane Quote-to-Split-Note workflows).
  bool appendQuotedText(String rawText, {String? sourceLabel}) {
    if (!_requireWritable()) return false;
    final page = _page;
    final layer = _editableLayer();
    if (page == null || layer == null) return false;
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return false;
    final quotedBody = trimmed
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .map((line) => '> $line')
        .join('\n');
    if (quotedBody.isEmpty) return false;
    final markdown = sourceLabel != null && sourceLabel.trim().isNotEmpty
        ? '$quotedBody\n\n— *${sourceLabel.trim()}*'
        : quotedBody;
    final pageW = page.width.isFinite && page.width > 0 ? page.width : 595.0;
    final pageH = page.height.isFinite && page.height > 0 ? page.height : 842.0;
    final left = page.background == PageBackground.cornell
        ? math.min(180.0, pageW * 0.28) + 18.0
        : 32.0;
    final boxW = math.max(180.0, pageW - left - 28.0);
    var top = page.background == PageBackground.cornell ? 86.0 : 36.0;
    for (final el in layer.elements) {
      if (el is TextElement) {
        final bottom = el.y + el.h + 14.0;
        if (bottom > top) top = bottom;
      }
    }
    final measured = measureMarkdownText(
      markdown: markdown,
      maxWidth: boxW,
      fontSize: 14,
      lineHeight: 1.45,
      color: _penColor,
      align: TextAlignment.left,
      opacity: 1,
    );
    final boxH = math.max(44.0, measured.height + 14.0);
    if (top + boxH > pageH - 20) {
      top = math.max(24.0, pageH - boxH - 20.0);
    }
    final element = TextElement(
      id: IdGenerator.next(),
      x: left,
      y: top,
      w: boxW,
      h: boxH,
      markdown: markdown,
      fontSize: 14,
      lineHeight: 1.45,
      color: _penColor,
      align: TextAlignment.left,
      opacity: 1,
    );
    final newLayer = layer.copyWith(elements: [...layer.elements, element]);
    _applyPageChange(
      page.copyWith(
        layers: [for (final l in page.layers) l.id == layer.id ? newLayer : l],
      ),
      label: 'quote',
    );
    return true;
  }

  bool quoteSelectedTextToNote() {
    if (!_requireWritable()) return false;
    if (!hasTextSelection) return false;
    final page = _page;
    final layer = _editableLayer();
    if (page == null || layer == null) return false;
    final raw = selectedText.trim();
    if (raw.isEmpty) return false;
    final quoteLines = raw
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .map((line) => '> $line')
        .join('\n');
    if (quoteLines.isEmpty) return false;
    final quads = selectedTextQuads;
    ui.Rect? union;
    for (final q in quads) {
      final b = q.bounds;
      if (!b.left.isFinite || !b.top.isFinite || !b.right.isFinite || !b.bottom.isFinite) {
        continue;
      }
      union = union == null ? b : union.expandToInclude(b);
    }
    final pageW = page.width.isFinite && page.width > 0 ? page.width : 600.0;
    final pageH = page.height.isFinite && page.height > 0 ? page.height : 800.0;
    const margin = 16.0;
    final boxW = (pageW * 0.52).clamp(160.0, math.max(160.0, pageW - margin * 2)).toDouble();
    final measured = measureMarkdownText(
      markdown: quoteLines,
      maxWidth: boxW,
      fontSize: 14,
      lineHeight: 1.45,
      color: _penColor,
      align: TextAlignment.left,
      opacity: 1,
    );
    final boxH = (measured.height + 16)
        .clamp(48.0, math.max(48.0, pageH - margin * 2))
        .toDouble();
    final anchorLeft = union?.left ?? margin;
    final anchorBottom = (union?.bottom ?? margin) + 12.0;
    final x = anchorLeft.clamp(margin, math.max(margin, pageW - margin - boxW)).toDouble();
    var y = anchorBottom;
    if (y + boxH > pageH - margin && union != null && union.top - 12.0 - boxH >= margin) {
      y = union.top - 12.0 - boxH;
    }
    y = y.clamp(margin, math.max(margin, pageH - margin - boxH)).toDouble();
    final element = TextElement(
      id: IdGenerator.next(),
      x: x,
      y: y,
      w: boxW,
      h: boxH,
      markdown: quoteLines,
      fontSize: 14,
      lineHeight: 1.45,
      color: _penColor,
    );
    _clearTextSelectionState();
    // In reading mode, avoid leaving an uneditable orange selection box over
    // the reading surface; in editing mode, select the new quote for easy move.
    _addElement(layer, element, label: 'quote', selectAfterAdd: !_readerMode);
    return true;
  }

  void setReaderMode(bool enabled) {
    if (_disposed) return;
    if (_readerMode == enabled) return;
    _commitLiveGestures();
    final wasScroll = _meta.isBook && _readerLayout == ReaderLayout.scroll;
    _readerMode = enabled;
    if (!enabled) {
      _readingPace.pause();
      _clearTextSelectionState();
      if (wasScroll) {
        _scrollVectorGeneration++;
        _readerWindowGeneration++;
        _readerAnchorGeneration++;
        _scrollWindow.clear();
        _scrollRasters.retain(const {});
        _readerScrollAnchorCandidatePageId = null;
        final page = _page;
        if (page != null) {
          // Returning to the regular paged editor owns its own single-page
          // assets and paged vector cache; schedule them immediately.
          _schedulePageResources(page);
        }
      }
    }
    _notify();
  }

  int _savedReadingStartIndex() {
    ReadingPosition? saved;
    try {
      saved = decodeReadingPosition(
        repository.getSetting(readingSettingKey(documentId)),
      );
    } catch (_) {
      saved = null;
    }
    final position = saved;
    if (position == null) return 0;
    final byId = _pages.indexWhere((page) => page.id == position.pageId);
    if (byId >= 0) return byId;
    if (position.pageIndex >= 0 && position.pageIndex < _pages.length) {
      return position.pageIndex;
    }
    return 0;
  }

  void _persistReadingPositionBestEffort() {
    if (_disposed || readOnly || !_meta.isBook) return;
    final page = _page;
    if (page == null) return;
    final encoded = encodeReadingPosition(
      ReadingPosition(pageId: page.id, pageIndex: _pageIndex),
    );
    if (encoded == null) return;
    try {
      repository.setSetting(readingSettingKey(documentId), encoded);
    } catch (_) {
      // Reading position persistence is best effort and never affects saving.
    }
  }

  void _replaceBookmarksFromDecoded(List<BookmarkEntry> decoded) {
    final validPageIds = {for (final page in _pages) page.id};
    final seen = <String>{};
    _bookmarks.clear();
    for (final entry in decoded) {
      if (!validPageIds.contains(entry.pageId)) continue;
      if (!seen.add(entry.pageId)) continue;
      _bookmarks.add(entry);
    }
  }

  void _loadBookmarksFromStorage() {
    try {
      final raw = repository.getSetting(bookmarksSettingKey(documentId));
      _replaceBookmarksFromDecoded(decodeBookmarks(raw));
    } catch (_) {
      _bookmarks.clear();
    }
  }

  Future<void> reloadBookmarks() async {
    if (_disposed) return;
    final String? raw;
    try {
      raw = repository.getSetting(bookmarksSettingKey(documentId));
    } catch (_) {
      return;
    }
    if (_disposed) return;
    _replaceBookmarksFromDecoded(decodeBookmarks(raw));
    _notify();
  }

  String _bookmarkStorageError(Object error) {
    if (error is MeowoException) {
      if (error.code == 'workspace_read_only' ||
          error.code == 'workspace_unavailable') {
        return error.code;
      }
    }
    return 'storage_failed';
  }

  String? _persistBookmarksCandidate(List<BookmarkEntry> next) {
    if (_disposed) return 'storage_failed';
    if (readOnly) return 'workspace_read_only';
    final encoded = encodeBookmarks(next);
    if (encoded == null) return 'bookmark_limit_reached';
    try {
      repository.setSetting(bookmarksSettingKey(documentId), encoded);
    } catch (error) {
      return _bookmarkStorageError(error);
    }
    _bookmarks
      ..clear()
      ..addAll(next);
    _notify();
    return null;
  }

  String? toggleBookmark(String pageId) {
    if (_disposed) return 'storage_failed';
    if (readOnly) return 'workspace_read_only';
    if (!_pages.any((page) => page.id == pageId)) return 'page_not_found';
    final existingIndex = _bookmarks.indexWhere(
      (entry) => entry.pageId == pageId,
    );
    final next = List<BookmarkEntry>.from(_bookmarks);
    if (existingIndex >= 0) {
      next.removeAt(existingIndex);
    } else {
      if (next.length >= maxBookmarkCount) return 'bookmark_limit_reached';
      next.add(BookmarkEntry(pageId: pageId, label: ''));
    }
    return _persistBookmarksCandidate(next);
  }

  String? setBookmarkLabel(String pageId, String label) {
    if (_disposed) return 'storage_failed';
    if (readOnly) return 'workspace_read_only';
    final index = _bookmarks.indexWhere((entry) => entry.pageId == pageId);
    if (index < 0) return 'bookmark_not_found';
    final normalized = normalizeBookmarkLabel(label);
    if (normalized == null) return 'invalid_bookmark_label';
    if (_bookmarks[index].label == normalized) return null;
    final next = List<BookmarkEntry>.from(_bookmarks);
    next[index] = _bookmarks[index].copyWith(label: normalized);
    return _persistBookmarksCandidate(next);
  }

  String? removeBookmark(String pageId) {
    if (_disposed) return 'storage_failed';
    if (readOnly) return 'workspace_read_only';
    final index = _bookmarks.indexWhere((entry) => entry.pageId == pageId);
    if (index < 0) return null;
    final next = List<BookmarkEntry>.from(_bookmarks)..removeAt(index);
    return _persistBookmarksCandidate(next);
  }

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
  void releaseBackgroundResources() {
    if (_disposed) return;
    _readingPace.pause();
    _rasters.clear();
    _scrollRasters.clear();
    _thumbnails.clear();
    assetCache.retain(const {});
    _clearZoomTile();
    _clearScrollZoomTiles();
  }

  /// Re-warms the active page's raster and asset representations if GPU caches
  /// were released while this tab was inactive in the background.
  void ensureForegroundResources() {
    if (_disposed) return;
    final page = _page;
    if (page == null) return;
    _schedulePageResources(page, includeVector: _rasters[page.id] == null);
  }

  Uint8List? peekThumbnail(PageSummary summary) => _thumbnails.peek(summary.id);

  Future<Uint8List?> thumbnailFor(PageSummary summary) {
    return _thumbnails.load(summary.id, () async {
      final model = _pageModelFor(summary);
      final lease = await assetCache.loadManyLease(_assetIdsFor(model));
      BookRasterPage? thumbRaster;
      var ownsThumbRaster = false;
      try {
        if (_disposed) return null;
        final longest = model.width > model.height ? model.width : model.height;
        final ratio = (220 / (longest <= 0 ? 1 : longest)).clamp(0.02, 0.6).toDouble();
        if (repository.supportsNativeRgbaRender &&
            _meta.isBook &&
            !model.isNotePage &&
            model.sourceIndex != null &&
            !(_meta.book?.encrypted ?? true)) {
          final cachedRaster = _rasters[model.id] ?? _scrollRasters[model.id];
          if (cachedRaster != null && !cachedRaster.isDisposed) {
            thumbRaster = cachedRaster;
            ownsThumbRaster = false;
          } else {
            try {
              final rendered = await NativeRenderWorker.runWithLowPriority(
                () => repository.renderBookPageRgba(
                  documentId,
                  model.sourceIndex!,
                  scale: math.max(0.15, ratio),
                ),
              );
              if (rendered != null && !_disposed) {
                final img = await decodeRgbaImage(
                  rendered.pixels,
                  rendered.width,
                  rendered.height,
                );
                thumbRaster = BookRasterCache.wrap(
                  img,
                  ui.Size(model.width, model.height),
                  math.max(0.15, ratio),
                );
                ownsThumbRaster = true;
              }
            } catch (_) {
              // Fall back to stored PNG if available.
            }
          }
        }
        if (_disposed) return null;
        final effectiveRaster =
            (thumbRaster != null && !thumbRaster.isDisposed) ? thumbRaster : null;
        return await renderPagedPagePng(
          document: _meta,
          page: model,
          images: lease.images,
          raster: effectiveRaster,
          pixelRatio: ratio,
          maxDimension: 320,
          maxPixels: 200000,
        );
      } finally {
        if (ownsThumbRaster) thumbRaster?.dispose();
        lease.release();
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Persistence
  // ---------------------------------------------------------------------------

  bool _requireWritable() {
    if (_disposed) return false;
    if (readOnly) {
      _notice('workspace_read_only');
      return false;
    }
    return true;
  }

  void _scheduleSave() {
    if (_disposed || readOnly || _pending.isEmpty) return;
    _saveGeneration++;
    final generation = _saveGeneration;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 650), () {
      if (generation == _saveGeneration) _saveNow();
    });
    _maxSaveTimer ??= Timer(const Duration(seconds: 3), () {
      _maxSaveTimer = null;
      _saveNow();
    });
    if (_saveStatus != SaveStatus.saving) {
      _setSaveStatus(SaveStatus.saving);
    }
  }

  bool _saveNow() {
    if (_disposed) return false;
    _saveTimer?.cancel();
    _saveTimer = null;
    if (_pending.isEmpty) {
      _maxSaveTimer?.cancel();
      _maxSaveTimer = null;
      if (_saveStatus != SaveStatus.saved) {
        _setSaveStatus(SaveStatus.saved);
      }
      return true;
    }
    final snapshot = _pending;
    // Replace the accumulator before calling into the repository so the
    // snapshot is not mutated by edits arriving while/after saving.
    _pending = SaveBatch();
    final wasFailed = _saveStatus == SaveStatus.failed;
    _setSaveStatus(SaveStatus.saving);
    _saveError = null;
    if (wasFailed) _notify();
    try {
      final updatedAt = repository.saveDocument(documentId, snapshot);
      _meta = _meta.copyWith(updatedAt: updatedAt);
      _setSaveStatus(SaveStatus.saved);
      _maxSaveTimer?.cancel();
      _maxSaveTimer = null;
      onDocumentChanged?.call(_meta);
      if (wasFailed) _notify();
      return true;
    } catch (error) {
      // Preserve chronological merge order: any edits added while saving
      // apply on top of the failed snapshot rather than being overwritten.
      snapshot.absorb(_pending);
      _pending = snapshot;
      _setSaveStatus(SaveStatus.failed);
      _saveError = error.toString();
      _maxSaveTimer?.cancel();
      _maxSaveTimer = null;
      _notify();
      _notice('save_failed');
      return false;
    }
  }

  /// Synchronously commits live gestures and flushes any pending debounced
  /// edits without suspending on async scroll-anchor page loads. Used by
  /// synchronous teardown paths like `WorkspaceController.dispose()`.
  bool flushSync() {
    if (_disposed) return false;
    _commitLiveGestures();
    _saveTimer?.cancel();
    _saveTimer = null;
    return _saveNow();
  }

  /// Commits pending edits immediately. Returns false when saving failed and
  /// the caller should not navigate away or close the document.
  Future<bool> flush() async {
    if (_disposed) return false;
    await _commitPendingScrollAnchorCandidate(loadMissing: true);
    if (_disposed) return false;
    _commitLiveGestures();
    _saveTimer?.cancel();
    _saveTimer = null;
    return _saveNow();
  }

  Future<void> _commitPendingScrollAnchorCandidate({
    required bool loadMissing,
  }) async {
    if (!_isScrollReaderActive) return;
    if (_saveStatus == SaveStatus.failed) return;
    final pageId = _readerScrollAnchorCandidatePageId;
    if (pageId == null) return;
    var index = _pages.indexWhere((page) => page.id == pageId);
    if (index < 0) return;
    var model = peekReaderPage(index);
    if (model == null) {
      if (!loadMissing) return;
      model = await loadReaderPageModel(
        index,
        shouldLoad: () =>
            _isScrollReaderActive &&
            _saveStatus != SaveStatus.failed &&
            _readerScrollAnchorCandidatePageId == pageId,
      );
      if (_disposed ||
          model == null ||
          model.id != pageId ||
          !_isScrollReaderActive ||
          _saveStatus == SaveStatus.failed) {
        return;
      }
      index = _pages.indexWhere((page) => page.id == pageId);
      if (index < 0) return;
    }
    if (_pageIndex == index && _page?.id == pageId) return;
    _readerAnchorGeneration++;
    _applyReaderScrollAnchor(index, model, _readerAnchorGeneration, notify: false);
  }

  void retrySave() {
    if (_disposed) return;
    _commitLiveGestures();
    _saveNow();
  }

  // ---------------------------------------------------------------------------
  // History
  // ---------------------------------------------------------------------------

  void _pushHistory(_HistoryEntry entry) {
    _undoStack.add(entry);
    _undoBytes += entry.weight;
    _redoStack.clear();
    while (_undoStack.length > _maxHistoryEntries ||
        (_undoBytes > _maxHistoryBytes && _undoStack.length > 1)) {
      final removed = _undoStack.removeAt(0);
      _undoBytes -= removed.weight;
    }
  }

  void undo() {
    if (_disposed) return;
    _commitLiveGestures();
    if (_undoStack.isEmpty) return;
    final entry = _undoStack.removeLast();
    _undoBytes -= entry.weight;
    entry.undo();
    _redoStack.add(entry);
    _notify();
  }

  void redo() {
    if (_disposed) return;
    _commitLiveGestures();
    if (_redoStack.isEmpty) return;
    final entry = _redoStack.removeLast();
    entry.redo();
    _undoStack.add(entry);
    _undoBytes += entry.weight;
    _notify();
  }

  void _resetTransformState() {
    _transformBeforePage = null;
    _transformOriginals = {};
    _transformStartBounds = null;
    _transformPivot = null;
  }

  void _resetEraseState() {
    _eraseBeforePage = null;
    _eraseChanged = false;
    _eraseNotified = false;
  }

  void _pruneSelection() {
    if (_selectedIds.isEmpty) return;
    final page = _page;
    if (page == null) {
      _selectedIds.clear();
      return;
    }
    final hiddenIds = hiddenMindmapElementIds;
    final visibleIds = <String>{};
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) continue;
      for (final element in layer.elements) {
        if (!hiddenIds.contains(element.id)) {
          visibleIds.add(element.id);
        }
      }
    }
    _selectedIds.removeWhere((id) => !visibleIds.contains(id));
  }

  int? _summaryAnnotationCountForPage(String pageId) {
    for (final summary in _pages) {
      if (summary.id == pageId) return summary.annotationCount;
    }
    return null;
  }

  void _updateSummaryForPage(PageModel page, {int? annotationCount}) {
    final index = _pages.indexWhere((summary) => summary.id == page.id);
    if (index < 0) return;
    final old = _pages[index];
    _pages[index] = old.copyWith(
      background: page.background,
      hasBody: page.body != null,
      annotationCount: annotationCount ?? page.annotationCount,
      margins: page.margins,
      title: page.title,
    );
  }

  void _syncSummaryAnnotationCount(PageModel page) {
    final index = _pages.indexWhere((summary) => summary.id == page.id);
    if (index < 0) return;
    final actual = page.annotationCount;
    if (_pages[index].annotationCount == actual) return;
    _updateSummaryForPage(page, annotationCount: actual);
  }

  void _applyPageChange(PageModel after, {required String label}) {
    if (_disposed) return;
    _commitLiveGestures();
    final current = _page;
    if (current == null || current.id != after.id) return;
    final before = _normalizedIndex(current, _pageIndex);
    final normalizedAfter = _normalizedIndex(after, _pageIndex);
    if (!identical(before, _page)) {
      _page = before;
      _cachePage(before);
    }
    final batch = diffPage(before, normalizedAfter);
    if (batch.isEmpty) return;
    final weight = estimateDiffWeight(before, normalizedAfter);
    _pushHistory(
      _HistoryEntry(
        label: label,
        weight: weight,
        undo: () => _restorePageModel(before, normalizedAfter),
        redo: () => _restorePageModel(normalizedAfter, before),
      ),
    );
    _cachePage(normalizedAfter);
    _page = normalizedAfter;
    _pruneDeletedTapeIds(before, normalizedAfter);
    _pruneFoldedMindmapRoots(normalizedAfter);
    _updateSummaryForPage(normalizedAfter);
    _pruneSelection();
    _pending.absorb(batch);
    _thumbnails.invalidatePage(normalizedAfter.id);
    final beforeAssets = _assetIdsFor(before);
    final afterAssets = _assetIdsFor(normalizedAfter);
    if (!setEquals(beforeAssets, afterAssets)) {
      _schedulePageResources(normalizedAfter, includeVector: false);
    }
    _scheduleSave();
    _notify();
  }

  void _finishLivePageChange(PageModel before, {required String label}) {
    if (_disposed) return;
    final afterRaw = _page;
    if (afterRaw == null || before.id != afterRaw.id) return;
    final beforePage = _normalizedIndex(before, _pageIndex);
    final after = _normalizedIndex(afterRaw, _pageIndex);
    final batch = diffPage(beforePage, after);
    if (batch.isEmpty) return;
    final weight = estimateDiffWeight(beforePage, after);
    _pushHistory(
      _HistoryEntry(
        label: label,
        weight: weight,
        undo: () => _restorePageModel(beforePage, after),
        redo: () => _restorePageModel(after, beforePage),
      ),
    );
    _pending.absorb(batch);
    _updateSummaryForPage(
      after,
      annotationCount: _summaryAnnotationCountForPage(after.id),
    );
    _pruneFoldedMindmapRoots(after);
    _pruneSelection();
    _thumbnails.invalidatePage(after.id);
    _scheduleSave();
    _notify();
  }

  /// Applies a history restore without pushing another history entry.
  void _restorePageModel(PageModel target, PageModel other) {
    if (_disposed) return;
    _cachePage(target);
    _updateSummaryForPage(target);
    _pending.absorb(diffPage(other, target));
    if (_page?.id == target.id) {
      _page = target;
      _pruneFoldedMindmapRoots(target);
      _pruneSelection();
      _resetTransformState();
      _schedulePageResources(target);
    }
    _thumbnails.invalidatePage(target.id);
    _scheduleSave();
  }

  // ---------------------------------------------------------------------------
  // Tools and brush state
  // ---------------------------------------------------------------------------

  void setTool(EditorTool tool, {ui.PointerDeviceKind? inputKind}) {
    if (_disposed) return;
    if (_meta.isBook && _readerMode && _readerLayout == ReaderLayout.scroll) {
      if (tool != EditorTool.hand &&
          tool != EditorTool.textSelect &&
          tool != EditorTool.pen &&
          tool != EditorTool.highlighter &&
          tool != EditorTool.eraser) {
        return;
      }
    }
    if (readOnly && _isMutatingTool(tool)) {
      _notice('workspace_read_only');
      return;
    }
    var slotChanged = false;
    if (!_readerMode) {
      if (inputKind == ui.PointerDeviceKind.touch) {
        slotChanged = _fingerTool != tool;
        _fingerTool = tool;
      } else if (inputKind == ui.PointerDeviceKind.stylus ||
          inputKind == ui.PointerDeviceKind.invertedStylus) {
        slotChanged = _stylusTool != tool;
        _stylusTool = tool;
      } else if (inputKind != null) {
        slotChanged = _tool != tool;
      } else {
        slotChanged = _fingerTool != tool || _stylusTool != tool;
        _fingerTool = tool;
        _stylusTool = tool;
      }
    }
    if (_tool == tool && !slotChanged) return;
    _commitLiveGestures();
    _tool = tool;
    if (tool != EditorTool.select) {
      _selectedIds.clear();
      _additiveSelection = false;
    }
    if (tool != EditorTool.textSelect) _clearTextSelectionState();
    if (tool == EditorTool.textSelect) {
      unawaited(loadCurrentPageReaderData());
    }
    _resetTransformState();
    _notify();
  }

  /// Restores the active toolbar display to the stylus tool when leaving
  /// Reader mode without overwriting the independent finger tool (default Hand).
  void restoreAnnotateTool() {
    if (_disposed) return;
    final target = readOnly ? EditorTool.hand : _stylusTool;
    _commitLiveGestures();
    _tool = target;
    if (target != EditorTool.select) {
      _selectedIds.clear();
      _additiveSelection = false;
    }
    if (target != EditorTool.textSelect) _clearTextSelectionState();
    _resetTransformState();
    _notify();
  }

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

  void _loadRecentColorsFromStorage([Map<String, String>? prefetched]) {
    _recentColors.clear();
    try {
      final raw = _readSetting(editorRecentColorsKey, prefetched);
      _recentColors.addAll(decodeRecentColors(raw));
    } catch (_) {
      _recentColors.clear();
    }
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
  EditorTool effectiveToolForPointer(ui.PointerDeviceKind kind) {
    if (_readerMode) {
      return _tool;
    }
    final assigned = switch (kind) {
      ui.PointerDeviceKind.touch => _fingerTool,
      ui.PointerDeviceKind.stylus ||
      ui.PointerDeviceKind.invertedStylus => _stylusTool,
      _ => _tool,
    };
    if (readOnly && _isMutatingTool(assigned)) {
      return EditorTool.hand;
    }
    return assigned;
  }

  void _loadInkGesturePrefsFromStorage([Map<String, String>? prefetched]) {
    var scribble = true;
    var straightHl = true;
    var multiFinger = true;
    var quickShape = true;
    try {
      scribble = decodeBoolSetting(
        _readSetting(editorScribbleToEraseKey, prefetched),
        fallback: true,
      );
      straightHl = decodeBoolSetting(
        _readSetting(editorSmartStraightHighlighterKey, prefetched),
        fallback: true,
      );
      multiFinger = decodeBoolSetting(
        _readSetting(editorMultiFingerGesturesKey, prefetched),
        fallback: true,
      );
      quickShape = decodeBoolSetting(
        _readSetting(editorQuickShapeKey, prefetched),
        fallback: true,
      );
    } catch (_) {}
    brushState.hydrateInkGesturePrefs(
      scribbleToErase: scribble,
      smartStraightHighlighter: straightHl,
      multiFingerGestures: multiFinger,
      quickShape: quickShape,
    );
  }

  void setScribbleToErase(bool enabled) {
    if (_disposed) return;
    brushState.setScribbleToErase(enabled);
    if (readOnly) return;
    try {
      repository.setSetting(editorScribbleToEraseKey, encodeBoolSetting(enabled));
    } catch (_) {}
  }

  void setSmartStraightHighlighter(bool enabled) {
    if (_disposed) return;
    brushState.setSmartStraightHighlighter(enabled);
    if (readOnly) return;
    try {
      repository.setSetting(
        editorSmartStraightHighlighterKey,
        encodeBoolSetting(enabled),
      );
    } catch (_) {}
  }

  void setMultiFingerGestures(bool enabled) {
    if (_disposed) return;
    brushState.setMultiFingerGestures(enabled);
    if (readOnly) return;
    try {
      repository.setSetting(
        editorMultiFingerGesturesKey,
        encodeBoolSetting(enabled),
      );
    } catch (_) {}
  }

  void setQuickShape(bool enabled) {
    if (_disposed) return;
    brushState.setQuickShape(enabled);
    if (readOnly) return;
    try {
      repository.setSetting(
        editorQuickShapeKey,
        encodeBoolSetting(enabled),
      );
    } catch (_) {}
  }

  void _loadCustomStampsFromStorage([Map<String, String>? prefetched]) {
    _customStamps.clear();
    try {
      final raw = _readSetting(customStampsSettingKey, prefetched);
      _customStamps.addAll(decodeCustomStamps(raw));
    } catch (_) {
      _customStamps.clear();
    }
  }

  void _saveCustomStampsToStorage() {
    if (readOnly) return;
    try {
      repository.setSetting(
        customStampsSettingKey,
        encodeCustomStamps(_customStamps),
      );
    } catch (_) {}
  }

  /// Inserts a reusable [VectorStamp] as an atomic undoable multi-stroke group
  /// and auto-selects it so the user can immediately reposition/scale/rotate it.
  bool insertStamp(
    VectorStamp stamp, {
    ui.Offset? center,
    double size = 92.0,
  }) {
    if (!_requireWritable()) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final layer = _editableLayer();
    if (layer == null) return false;
    final targetCenter =
        center ?? ui.Offset(page.width * 0.5, page.height * 0.42);
    final elements = materializeStampStrokes(
      stamp,
      center: targetCenter,
      size: size,
      defaultColor: penColor,
      defaultWidth: penWidth.clamp(1.6, 5.0),
      nextId: IdGenerator.next,
    );
    if (elements.isEmpty) return false;
    final newLayer = layer.copyWith(elements: [...layer.elements, ...elements]);
    _applyPageChange(
      page.copyWith(
        layers: [for (final l in page.layers) l.id == layer.id ? newLayer : l],
      ),
      label: 'stamp',
    );
    _tool = EditorTool.select;
    _selectedIds
      ..clear()
      ..addAll(elements.map((e) => e.id));
    _notify();
    return true;
  }

  /// Captures the currently selected strokes into [customStamps] (`editor.customStamps`).
  bool saveSelectionAsStamp(String name) {
    if (!_requireWritable()) return false;
    if (_customStamps.length >= maxCustomStamps) return false;
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return false;
    final strokes = <StrokeElement>[];
    for (final id in _selectedIds) {
      final el = page.elementById(id);
      if (el is StrokeElement) strokes.add(el);
    }
    if (strokes.isEmpty) return false;
    final stamp = stampFromSelectedStrokes(
      id: IdGenerator.next(),
      name: name,
      strokes: strokes,
    );
    if (stamp == null) return false;
    _customStamps.insert(0, stamp);
    _saveCustomStampsToStorage();
    _notify();
    return true;
  }

  /// Removes a saved custom stamp by [stampId].
  bool deleteCustomStamp(String stampId) {
    if (!_requireWritable()) return false;
    final before = _customStamps.length;
    _customStamps.removeWhere((s) => s.id == stampId);
    if (_customStamps.length == before) return false;
    _saveCustomStampsToStorage();
    _notify();
    return true;
  }

  void _recordRecentColor(ui.Color color) {
    final argb = color.toARGB32();
    if (((argb >> 24) & 0xff) != 0xff) return;
    if (_recentColors.isNotEmpty &&
        _recentColors.first.toARGB32() == argb) {
      return;
    }
    _recentColors.removeWhere((existing) => existing.toARGB32() == argb);
    _recentColors.insert(0, color);
    if (_recentColors.length > maxRecentColors) {
      _recentColors.removeRange(maxRecentColors, _recentColors.length);
    }
    if (readOnly) return;
    try {
      final encoded = encodeRecentColors(_recentColors);
      if (encoded != null) {
        repository.setSetting(editorRecentColorsKey, encoded);
      }
    } catch (_) {
      // Recent color persistence is best effort and never affects editing.
    }
  }

  void setActiveColor(ui.Color color) {
    if (_disposed) return;
    if (_tool == EditorTool.highlighter) {
      _highlighterColor = color;
    } else {
      _penColor = color;
    }
    _recordRecentColor(color);
    _notify();
  }

  void applyBrushPreset(BrushPreset preset) {
    if (_disposed) return;
    final color = preset.color;
    final width = preset.width;
    if (_tool == EditorTool.highlighter) {
      _highlighterColor = color;
      _highlighterWidth = width;
    } else {
      _penColor = color;
      _penWidth = width;
    }
    _notify();
  }

  void setActiveWidth(double width) {
    if (_disposed) return;
    final clamped = width.clamp(0.5, 64.0).toDouble();
    if (_tool == EditorTool.highlighter) {
      _highlighterWidth = clamped;
    } else {
      _penWidth = clamped;
    }
    _notify();
  }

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

  PageLayer? _editableLayer() {
    final page = _page;
    if (page == null) return null;
    final layer = activeLayer;
    if (layer == null) return null;
    if (!layer.visible) {
      _notice('layer_hidden');
      return null;
    }
    if (layer.locked) {
      _notice('layer_locked');
      return null;
    }
    return layer;
  }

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

  bool _ensureScrollEditPage(int pageIndex) {
    if (_disposed || !_requireWritable()) return false;
    if (pageIndex < 0 || pageIndex >= _pages.length) return false;
    final summary = _pages[pageIndex];
    if (_page != null && _page!.id == summary.id && _pageIndex == pageIndex) {
      return true;
    }
    final model = peekReaderPage(pageIndex);
    if (model == null) return false;
    _commitLiveGestures();
    _pageIndex = pageIndex;
    _page = _normalizedIndex(model, pageIndex);
    _activeLayerId = _page!.layers.isEmpty ? null : _page!.layers.first.id;
    _selectedIds.clear();
    _readerScrollAnchorCandidatePageId = summary.id;
    return true;
  }

  /// Commits a stroke drawn directly on page [pageIndex] in continuous scroll.
  bool addScrollStroke(
    int pageIndex,
    List<ui.Offset> points,
    List<double> pressures,
    bool highlighter, {
    BrushKind? brush,
  }) {
    if (!_ensureScrollEditPage(pageIndex)) return false;
    addStroke(points, pressures, highlighter, brush: brush);
    return true;
  }

  /// Atomically erases ink strokes on page [pageIndex] intersected by a
  /// Scribble-to-Erase gesture in continuous scroll mode.
  int scribbleEraseScrollStrokes(
    int pageIndex,
    List<ui.Offset> scribblePoints, {
    double extraRadius = 4.0,
  }) {
    if (!_ensureScrollEditPage(pageIndex)) return 0;
    return scribbleEraseIntersectingStrokes(
      scribblePoints,
      extraRadius: extraRadius,
    );
  }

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
  }) {
    if (!_requireWritable()) return;
    final layer = _editableLayer();
    final page = _page;
    if (layer == null || page == null || points.isEmpty) return;
    final effectiveBrush = highlighter
        ? BrushKind.ballpoint
        : (brush ?? brushState.penBrush);
    final element = StrokeElement(
      id: IdGenerator.next(),
      color: highlighter ? _highlighterColor : _penColor,
      width: highlighter ? _highlighterWidth : _penWidth,
      opacity: 1,
      highlighter: highlighter,
      brush: effectiveBrush,
      points: [
        for (var i = 0; i < points.length; i++)
          StrokePoint(points[i], i < pressures.length ? pressures[i] : 1),
      ],
    );
    final newLayer = layer.copyWith(elements: [...layer.elements, element]);
    _applyPageChange(
      page.copyWith(
        layers: [for (final l in page.layers) l.id == layer.id ? newLayer : l],
      ),
      label: 'stroke',
    );
    onElementCommitted?.call(_pageIndex, element.id);
  }

  bool addShape({
    required ShapeKind kind,
    required ui.Offset start,
    required ui.Offset end,
    double minimumExtent = 2.0,
    bool constrain = false,
  }) {
    if (!_requireWritable()) return false;
    final polyline = shapePolyline(
      kind,
      start,
      end,
      minimumExtent: minimumExtent,
      constrain: constrain,
    );
    if (polyline == null) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final layer = _editableLayer();
    if (layer == null) return false;
    final element = StrokeElement(
      id: IdGenerator.next(),
      color: penColor,
      width: penWidth,
      opacity: 1,
      highlighter: false,
      brush: brushState.penBrush == BrushKind.dashed
          ? BrushKind.dashed
          : BrushKind.ballpoint,
      points: [for (final point in polyline) StrokePoint(point, 1.0)],
    );
    final newLayer = layer.copyWith(elements: [...layer.elements, element]);
    _applyPageChange(
      page.copyWith(
        layers: [for (final l in page.layers) l.id == layer.id ? newLayer : l],
      ),
      label: 'shape',
    );
    onElementCommitted?.call(_pageIndex, element.id);
    return true;
  }

  void eraseBegin() {
    if (_disposed || readOnly) return;
    if (_eraseBeforePage != null) eraseEnd();
    final page = _page;
    _eraseBeforePage = page;
    _eraseChanged = false;
    _eraseNotified = false;
    if (page != null) _syncSummaryAnnotationCount(page);
  }

  void eraseAt(ui.Offset point) => eraseSegment(point, point);

  /// Sweeps the eraser along the capsule from [from] to [to] so fast pointer
  /// drags never tunnel through thin strokes.
  void eraseSegment(ui.Offset from, ui.Offset to) {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null) return;
    if (_eraseBeforePage == null) {
      _eraseBeforePage = page;
      _eraseChanged = false;
      _syncSummaryAnnotationCount(page);
    }
    final baseCount = _summaryAnnotationCountForPage(page.id) ?? page.annotationCount;
    final active = activeLayer;
    final candidates = _eraseAllLayers
        ? page.layers.where((layer) => layer.visible && !layer.locked).toList()
        : [
            if (active != null && active.visible && !active.locked) active,
          ];
    if (candidates.isEmpty) {
      if (!_eraseNotified) {
        _eraseNotified = true;
        _notice(active == null || !active.visible ? 'layer_hidden' : 'layer_locked');
      }
      return;
    }
    var changed = false;
    var totalDelta = 0;
    final newLayers = <PageLayer>[];
    final singlePoint = (to - from).distanceSquared <= 1e-6;
    final hiddenIds = hiddenMindmapElementIds;
    for (final layer in page.layers) {
      if (!candidates.any((candidate) => candidate.id == layer.id)) {
        newLayers.add(layer);
        continue;
      }
      final oldLength = layer.elements.length;
      final elements = List<CanvasElement>.from(layer.elements);
      for (var i = elements.length - 1; i >= 0; i--) {
        final element = elements[i];
        if (hiddenIds.contains(element.id)) continue;
        if (element is! StrokeElement) continue;
        if (_eraserHighlighterOnly && !element.highlighter) continue;
        final radius = element.width * 0.5 + _eraserRadius;
        final hits = singlePoint
            ? strokeTouches(element, to, radius)
            : strokeTouchesSegment(element, from, to, radius);
        if (!hits) continue;
        changed = true;
        if (_eraserMode == EraserMode.stroke) {
          elements.removeAt(i);
        } else {
          final parts = singlePoint
              ? splitStroke(element, to, radius)
              : splitStrokeBySegment(element, from, to, radius);
          elements.removeAt(i);
          elements.insertAll(i, parts);
        }
      }
      totalDelta += elements.length - oldLength;
      newLayers.add(layer.copyWith(elements: elements));
    }
    if (!changed) return;
    _eraseChanged = true;
    _page = page.copyWith(layers: newLayers);
    _cachePage(_page!);
    _updateSummaryForPage(
      _page!,
      annotationCount: math.max(0, baseCount + totalDelta),
    );
    final hadSelection = _selectedIds.isNotEmpty;
    _pruneSelection();
    if (hadSelection != _selectedIds.isNotEmpty) {
      _notify();
    } else {
      _notifyCanvasOnly();
    }
  }

  void eraseEnd() {
    if (_disposed) {
      _eraseBeforePage = null;
      _eraseChanged = false;
      _eraseNotified = false;
      return;
    }
    final before = _eraseBeforePage;
    _eraseBeforePage = null;
    if (before != null && _eraseChanged) {
      _finishLivePageChange(before, label: 'erase');
    }
    _eraseChanged = false;
    _eraseNotified = false;
  }

  // ---------------------------------------------------------------------------
  // Selection, transforms, clipboard
  // ---------------------------------------------------------------------------

  void clearSelection() {
    if (_disposed) return;
    if (_transformBeforePage != null) endSelectionTransform();
    if (_selectedIds.isEmpty && _transformBeforePage == null) return;
    _selectedIds.clear();
    _resetTransformState();
    _notify();
  }

  bool selectAt(ui.Offset point, {bool additive = false}) {
    if (_disposed) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final hiddenIds = hiddenMindmapElementIds;
    for (final layer in page.layers.reversed) {
      if (!layer.visible || layer.locked) continue;
      for (final element in layer.elements.reversed) {
        if (hiddenIds.contains(element.id)) continue;
        final bool hit;
        switch (element) {
          case StrokeElement():
            hit = strokeTouches(
              element,
              point,
              math.max(8.0, element.width * 0.5 + 6.0),
            );
          case TextElement():
            hit = rotatedRectContains(
              element.bounds,
              element.rotation,
              point,
              inflate: 4,
            );
          case ImageElement():
            hit = rotatedRectContains(
              element.bounds,
              element.rotation,
              point,
              inflate: 4,
            );
          case AttachmentElement():
            hit = rotatedRectContains(
              element.bounds,
              element.rotation,
              point,
              inflate: 4,
            );
        }
        if (hit) {
          if (!additive) {
            _selectedIds
              ..clear()
              ..add(element.id);
          } else if (!_selectedIds.remove(element.id)) {
            _selectedIds.add(element.id);
          }
          _resetTransformState();
          _notify();
          return true;
        }
      }
    }
    if (additive) return false;
    if (_selectedIds.isNotEmpty) {
      _selectedIds.clear();
      _notify();
    }
    return false;
  }

  void selectByPolygon(List<ui.Offset> polygon, bool rectangle, {bool additive = false}) {
    if (_disposed) return;
    _commitLiveGestures();
    final page = _page;
    if (page == null || polygon.length < 3) return;
    final bounds = boundsOfPoints(polygon);
    final hits = <String>{};
    final hiddenIds = hiddenMindmapElementIds;
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) continue;
      for (final element in layer.elements) {
        if (hiddenIds.contains(element.id)) continue;
        final bool hit;
        if (element is StrokeElement) {
          hit = rectangle
              ? strokeIntersectsRect(element, bounds)
              : strokeIntersectsPolygon(element, polygon);
        } else {
          final double rot = switch (element) {
            TextElement() => element.rotation,
            ImageElement() => element.rotation,
            AttachmentElement() => element.rotation,
            StrokeElement() => 0,
          };
          hit = rotatedRectIntersectsPolygon(element.bounds, rot, polygon);
        }
        if (hit) hits.add(element.id);
      }
    }
    if (additive) {
      if (hits.isEmpty) return;
      _selectedIds.addAll(hits);
      _pruneSelection();
    } else {
      _selectedIds
        ..clear()
        ..addAll(hits);
    }
    _resetTransformState();
    _notify();
  }

  bool selectAll() {
    if (_disposed) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final next = <String>{};
    final hiddenIds = hiddenMindmapElementIds;
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) continue;
      for (final element in layer.elements) {
        if (!hiddenIds.contains(element.id)) {
          next.add(element.id);
        }
      }
    }
    final changed = !setEquals(_selectedIds, next);
    if (!changed) return false;
    _selectedIds
      ..clear()
      ..addAll(next);
    _resetTransformState();
    _notify();
    return next.isNotEmpty;
  }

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

  bool alignSelection(SelectionAlign align) {
    if (!_requireWritable()) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final entries = _selectedVisibleEntries(page);
    if (entries.length < 2) return false;
    var union = entries.first.bounds;
    for (var i = 1; i < entries.length; i++) {
      union = union.expandToInclude(entries[i].bounds);
    }
    final replacements = <String, CanvasElement>{};
    for (final entry in entries) {
      final bounds = entry.bounds;
      final delta = switch (align) {
        SelectionAlign.left => ui.Offset(union.left - bounds.left, 0),
        SelectionAlign.centerHorizontal => ui.Offset(
          union.center.dx - bounds.center.dx,
          0,
        ),
        SelectionAlign.right => ui.Offset(union.right - bounds.right, 0),
        SelectionAlign.top => ui.Offset(0, union.top - bounds.top),
        SelectionAlign.centerVertical => ui.Offset(
          0,
          union.center.dy - bounds.center.dy,
        ),
        SelectionAlign.bottom => ui.Offset(0, union.bottom - bounds.bottom),
      };
      if (!delta.dx.isFinite || !delta.dy.isFinite) return false;
      if (delta.dx.abs() < 1e-9 && delta.dy.abs() < 1e-9) continue;
      replacements[entry.element.id] = entry.element.translated(delta);
    }
    if (replacements.isEmpty) return false;
    _applyPageChange(_replaceElements(page, replacements), label: 'arrange');
    return true;
  }

  bool distributeSelection({required bool horizontal}) {
    if (!_requireWritable()) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final entries = _selectedVisibleEntries(page);
    if (entries.length < 3) return false;
    double startOf(ui.Rect rect) => horizontal ? rect.left : rect.top;
    double endOf(ui.Rect rect) => horizontal ? rect.right : rect.bottom;
    double sizeOf(ui.Rect rect) => horizontal ? rect.width : rect.height;
    entries.sort((a, b) {
      final compare = startOf(a.bounds).compareTo(startOf(b.bounds));
      if (compare != 0) return compare;
      return a.element.id.compareTo(b.element.id);
    });
    var totalSize = 0.0;
    var maxEnd = -double.infinity;
    for (final entry in entries) {
      totalSize += sizeOf(entry.bounds);
      final e = endOf(entry.bounds);
      if (e > maxEnd) maxEnd = e;
    }
    final minStart = startOf(entries.first.bounds);
    final span = math.max(endOf(entries.last.bounds), maxEnd) - minStart;
    final gap = (span - totalSize) / (entries.length - 1);
    if (!gap.isFinite) return false;
    final replacements = <String, CanvasElement>{};
    var cursor = endOf(entries.first.bounds);
    for (var i = 1; i < entries.length - 1; i++) {
      final entry = entries[i];
      final targetStart = cursor + gap;
      final deltaValue = targetStart - startOf(entry.bounds);
      if (!deltaValue.isFinite) return false;
      cursor = targetStart + sizeOf(entry.bounds);
      if (deltaValue.abs() < 1e-9) continue;
      final delta = horizontal
          ? ui.Offset(deltaValue, 0)
          : ui.Offset(0, deltaValue);
      replacements[entry.element.id] = entry.element.translated(delta);
    }
    if (replacements.isEmpty) return false;
    _applyPageChange(_replaceElements(page, replacements), label: 'arrange');
    return true;
  }

  bool bringSelectionToFront() => _reorderSelectionZ(toFront: true);

  bool sendSelectionToBack() => _reorderSelectionZ(toFront: false);

  bool _reorderSelectionZ({required bool toFront}) {
    if (!_requireWritable()) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return false;
    var changed = false;
    final newLayers = <PageLayer>[];
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) {
        newLayers.add(layer);
        continue;
      }
      final selected = <CanvasElement>[];
      final unselected = <CanvasElement>[];
      for (final element in layer.elements) {
        if (_selectedIds.contains(element.id)) {
          selected.add(element);
        } else {
          unselected.add(element);
        }
      }
      if (selected.isEmpty || unselected.isEmpty) {
        newLayers.add(layer);
        continue;
      }
      final reordered = toFront
          ? <CanvasElement>[...unselected, ...selected]
          : <CanvasElement>[...selected, ...unselected];
      var sameOrder = true;
      for (var i = 0; i < reordered.length; i++) {
        if (reordered[i].id != layer.elements[i].id) {
          sameOrder = false;
          break;
        }
      }
      if (sameOrder) {
        newLayers.add(layer);
        continue;
      }
      changed = true;
      newLayers.add(layer.copyWith(elements: reordered));
    }
    if (!changed) return false;
    _applyPageChange(page.copyWith(layers: newLayers), label: 'arrange');
    return true;
  }

  Map<String, CanvasElement> _collectSelectedWithFoldedDescendants(
    PageModel page,
  ) {
    final originals = <String, CanvasElement>{};
    for (final id in _selectedIds) {
      final element = page.elementById(id);
      if (element != null) originals[id] = element;
    }
    if (_foldedMindmapRoots.isNotEmpty) {
      final graph = _currentMindmapGraph();
      final hidden = hiddenMindmapElementIds;
      if (graph != null && hidden.isNotEmpty) {
        final editableIds = <String>{};
        for (final layer in page.layers) {
          if (!layer.visible || layer.locked) continue;
          for (final el in layer.elements) {
            editableIds.add(el.id);
          }
        }
        for (final id in List<String>.of(originals.keys)) {
          if (!_foldedMindmapRoots.contains(id)) continue;
          for (final descId in graph.descendantsOf(id)) {
            if (hidden.contains(descId) && editableIds.contains(descId)) {
              final el = page.elementById(descId);
              if (el != null) originals[descId] = el;
            }
          }
        }
      }
    }
    return originals;
  }

  void beginSelectionTransform() {
    if (_disposed || readOnly) return;
    if (_transformBeforePage != null) endSelectionTransform();
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return;
    _transformBeforePage = page;
    _transformStartBounds = selectionBounds;
    _transformPivot = _transformStartBounds?.center;
    _transformOriginals = _collectSelectedWithFoldedDescendants(page);
  }

  void updateSelectionRotation(double radians) {
    if (_disposed || readOnly || !radians.isFinite) return;
    final before = _transformBeforePage;
    final originals = _transformOriginals;
    final pivot = _transformPivot;
    if (before == null || originals.isEmpty || pivot == null) return;
    final replacements = <String, CanvasElement>{};
    for (final entry in originals.entries) {
      final el = entry.value;
      if (el is StrokeElement &&
          el.isConnector &&
          !originals.containsKey(el.fromElementId) &&
          !originals.containsKey(el.toElementId)) {
        // Rotating a standalone connector detaches it so it won't snap back.
        replacements[entry.key] =
            el.rotated(pivot, radians).copyWith(clearConnector: true);
      } else {
        replacements[entry.key] = el.rotated(pivot, radians);
      }
    }
    if (replacements.isEmpty) return;
    final newPage = _replaceElements(before, replacements);
    _page = newPage;
    _cachePage(newPage);
    _notifyCanvasOnly();
  }

  /// Reflows a single selected [TextElement]'s horizontal bounds without
  /// altering its [fontSize], auto-expanding height to keep content visible.
  void updateSelectionTextReflow(double left, double right) {
    if (_disposed || readOnly || !left.isFinite || !right.isFinite) return;
    final before = _transformBeforePage;
    final originals = _transformOriginals;
    if (before == null || originals.length != 1) return;
    final entry = originals.entries.first;
    final orig = entry.value;
    if (orig is! TextElement) return;
    final nextW = (right - left).clamp(60.0, 2400.0).toDouble();
    final metrics = measureMarkdownText(
      markdown: orig.markdown,
      maxWidth: nextW,
      fontSize: orig.fontSize,
      lineHeight: orig.lineHeight,
      color: orig.color,
      align: orig.align,
      opacity: orig.opacity,
    );
    final nextH = math.max(40.0, metrics.height + 12.0);
    final updated = orig.copyWith(x: left, w: nextW, h: nextH);
    final newPage = _replaceElements(before, {entry.key: updated});
    _page = newPage;
    _cachePage(newPage);
    _notifyCanvasOnly();
  }

  bool recolorSelectedStrokes(ui.Color color, {bool? highlighterOnly}) {
    if (!_requireWritable()) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return false;
    final replacements = <String, CanvasElement>{};
    for (final entry in _selectedVisibleEntries(page)) {
      final el = entry.element;
      if (el is StrokeElement &&
          (highlighterOnly == null || el.highlighter == highlighterOnly) &&
          el.color.toARGB32() != color.toARGB32()) {
        replacements[el.id] = el.copyWith(color: color);
      }
    }
    if (replacements.isEmpty) return false;
    _recordRecentColor(color);
    _applyPageChange(_replaceElements(page, replacements), label: 'style');
    return true;
  }

  bool setSelectedStrokesWidth(double width, {bool? highlighterOnly}) {
    if (!_requireWritable() || !width.isFinite) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return false;
    final clamped = width.clamp(0.5, 64.0).toDouble();
    final replacements = <String, CanvasElement>{};
    for (final entry in _selectedVisibleEntries(page)) {
      final el = entry.element;
      if (el is StrokeElement &&
          (highlighterOnly == null || el.highlighter == highlighterOnly) &&
          (el.width - clamped).abs() > 1e-4) {
        replacements[el.id] = el.copyWith(width: clamped);
      }
    }
    if (replacements.isEmpty) return false;
    _applyPageChange(_replaceElements(page, replacements), label: 'style');
    return true;
  }

  bool setSelectedStrokesBrush(BrushKind brush) {
    if (!_requireWritable()) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return false;
    final replacements = <String, CanvasElement>{};
    for (final entry in _selectedVisibleEntries(page)) {
      final el = entry.element;
      if (el is StrokeElement && !el.highlighter && el.brush != brush) {
        replacements[el.id] = el.copyWith(brush: brush);
      }
    }
    if (replacements.isEmpty) return false;
    _applyPageChange(_replaceElements(page, replacements), label: 'style');
    return true;
  }

  bool convertSelectedStrokesToShapes() {
    if (!_requireWritable()) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return false;
    final replacements = <String, CanvasElement>{};
    for (final entry in _selectedVisibleEntries(page)) {
      final el = entry.element;
      if (el is! StrokeElement || el.points.length < 4) continue;
      final snapped = recognizeQuickShape(
        [for (final p in el.points) p.offset],
        lineOnly: el.highlighter,
      );
      if (snapped == null || snapped.length < 2) continue;
      replacements[el.id] = el.copyWith(
        points: [for (final o in snapped) StrokePoint(o, 1.0)],
      );
    }
    if (replacements.isEmpty) return false;
    _applyPageChange(_replaceElements(page, replacements), label: 'shape');
    return true;
  }

  void updateSelectionTranslation(ui.Offset totalDelta) {
    if (_disposed || readOnly) return;
    final before = _transformBeforePage;
    final originals = _transformOriginals;
    if (before == null || originals.isEmpty) return;
    final newPage = _replaceElements(
      before,
      originals.map((id, element) {
        if (element is StrokeElement &&
            element.isConnector &&
            !originals.containsKey(element.fromElementId) &&
            !originals.containsKey(element.toElementId)) {
          return MapEntry(
            id,
            element.translated(totalDelta).copyWith(clearConnector: true),
          );
        }
        return MapEntry(id, element.translated(totalDelta));
      }),
    );
    _page = newPage;
    _cachePage(newPage);
    _notifyCanvasOnly();
  }

  void updateSelectionScale(ui.Rect bounds) {
    if (_disposed || readOnly) return;
    final before = _transformBeforePage;
    final originals = _transformOriginals;
    final start = _transformStartBounds;
    if (before == null || originals.isEmpty || start == null) return;
    if (start.width <= 0 || start.height <= 0) return;
    final newPage = _replaceElements(
      before,
      originals.map((id, element) {
        if (element is StrokeElement && element.isConnector) {
          final endpointMoving =
              originals.containsKey(element.fromElementId) ||
              originals.containsKey(element.toElementId);
          if (endpointMoving) {
            // Preserve crisp connector stroke width; _rerouteConnectedStrokes
            // regenerates its Bézier & arrowhead geometry cleanly.
            return MapEntry(id, element);
          }
          return MapEntry(
            id,
            element.scaled(start, bounds).copyWith(clearConnector: true),
          );
        }
        return MapEntry(id, element.scaled(start, bounds));
      }),
    );
    _page = newPage;
    _cachePage(newPage);
    _notifyCanvasOnly();
  }

  void endSelectionTransform() {
    final before = _transformBeforePage;
    _resetTransformState();
    if (_disposed || before == null) return;
    _finishLivePageChange(before, label: 'transform');
  }

  void nudgeSelection(ui.Offset delta) {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return;
    final originals = _collectSelectedWithFoldedDescendants(page);
    if (originals.isEmpty) return;
    final after = _replaceElements(
      page,
      originals.map((id, element) {
        if (element is StrokeElement &&
            element.isConnector &&
            !originals.containsKey(element.fromElementId) &&
            !originals.containsKey(element.toElementId)) {
          return MapEntry(
            id,
            element.translated(delta).copyWith(clearConnector: true),
          );
        }
        return MapEntry(id, element.translated(delta));
      }),
    );
    _applyPageChange(after, label: 'transform');
  }

  PageModel _replaceElements(PageModel page, Map<String, CanvasElement> replacements) {
    final updated = page.copyWith(
      layers: [
        for (final layer in page.layers)
          if (layer.elements.any((element) => replacements.containsKey(element.id)))
            layer.copyWith(
              elements: [
                for (final element in layer.elements)
                  replacements[element.id] ?? element,
              ],
            )
          else
            layer,
      ],
    );
    return _rerouteConnectedStrokes(updated, replacements.keys);
  }

  /// Automatically re-routes any live Study Board connector [StrokeElement]
  /// whose source or target element moved, resized, or rotated. Fast O(1)
  /// skip when no connectors exist on the page.
  PageModel _rerouteConnectedStrokes(
    PageModel page,
    Iterable<String> movedIds,
  ) {
    final movedSet = movedIds is Set<String> ? movedIds : movedIds.toSet();
    if (movedSet.isEmpty) return page;
    var hasAffected = false;
    for (final layer in page.layers) {
      for (final el in layer.elements) {
        if (el is StrokeElement &&
            el.isConnector &&
            (movedSet.contains(el.fromElementId) ||
                movedSet.contains(el.toElementId))) {
          hasAffected = true;
          break;
        }
      }
      if (hasAffected) break;
    }
    if (!hasAffected) return page;

    final byId = <String, CanvasElement>{};
    final outgoingCounts = <String, int>{};
    for (final layer in page.layers) {
      for (final el in layer.elements) {
        byId[el.id] = el;
        if (el is StrokeElement && el.isConnector) {
          final fromId = el.fromElementId!;
          outgoingCounts[fromId] = (outgoingCounts[fromId] ?? 0) + 1;
        }
      }
    }

    return page.copyWith(
      layers: [
        for (final layer in page.layers)
          if (layer.locked)
            layer
          else
            layer.copyWith(
              elements: [
                for (final el in layer.elements)
                  if (el is StrokeElement &&
                      el.isConnector &&
                      (movedSet.contains(el.fromElementId) ||
                          movedSet.contains(el.toElementId)) &&
                      byId.containsKey(el.fromElementId) &&
                      byId.containsKey(el.toElementId))
                    (() {
                      final fromB = connectorElementBounds(
                        byId[el.fromElementId!]!,
                      );
                      final toB = connectorElementBounds(
                        byId[el.toElementId!]!,
                      );
                      // Preserve horizontal Mindmap arrow ports for branching
                      // tree parents (>=2 children) in distinct columns while
                      // keeping freeform 2-card auto-port switching intact!
                      final isMindmapBranch =
                          (outgoingCounts[el.fromElementId!] ?? 0) >= 2;
                      final preferHorizontal =
                          _meta.isInfinite &&
                          isMindmapBranch &&
                          (fromB.right <= toB.left + 12.0 ||
                              toB.right <= fromB.left + 12.0);
                      return el.copyWith(
                        points: buildConnectorArrowPoints(
                          fromB,
                          toB,
                          forceHorizontal: preferHorizontal,
                        ),
                      );
                    })()
                  else
                    el,
              ],
            ),
      ],
    );
  }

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
  }) {
    if (!_requireWritable()) return null;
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
    final markdown = formatStudyBoardExcerptMarkdown(
      sourceTitle: sourceTitle,
      sourcePageIndex: sourcePageIndex,
      excerpt: excerpt,
      isInfiniteSource: isInfiniteSource,
    );
    return addCustomMarkdownCard(markdown: markdown);
  }

  /// Adds a freely authored Markdown card onto the current page's editable
  /// layer using the spatial masonry layout.
  TextElement? addCustomMarkdownCard({required String markdown}) {
    if (!_requireWritable()) return null;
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
    final trimmed = markdown.trim();
    if (trimmed.isEmpty) return null;
    final inkColor =
        _paperTone.isDark ? const ui.Color(0xFFE8E6E1) : AppColors.ink;
    final cardWidth = _meta.isInfinite
        ? 292.0
        : math.min(280.0, math.max(180.0, page.width - 72.0));
    final metrics = measureMarkdownText(
      markdown: trimmed,
      maxWidth: cardWidth,
      fontSize: 15.0,
      lineHeight: 1.45,
      color: inkColor,
      align: TextAlignment.left,
    );
    final cardHeight = (metrics.height + 16.0).clamp(64.0, 380.0).toDouble();
    final origin = computeNextStudyBoardCardOrigin(
      page,
      cardWidth: cardWidth,
      cardHeight: cardHeight,
      columns: _meta.isInfinite ? 3 : 2,
    );
    final x = _meta.isInfinite
        ? origin.dx
        : origin.dx.clamp(24.0, math.max(24.0, page.width - cardWidth - 24.0));
    final y = _meta.isInfinite
        ? origin.dy
        : origin.dy.clamp(24.0, math.max(24.0, page.height - cardHeight - 24.0));
    final card = TextElement(
      id: IdGenerator.next(),
      x: x.toDouble(),
      y: y.toDouble(),
      w: cardWidth,
      h: cardHeight,
      markdown: trimmed,
      fontSize: 15.0,
      lineHeight: 1.45,
      color: inkColor,
      align: TextAlignment.left,
      opacity: 1.0,
      cardTint: _meta.isInfinite ? CardTint.paper : CardTint.none,
    );
    final nextLayer = layer.copyWith(elements: [...layer.elements, card]);
    final after = page.copyWith(
      layers: [for (final l in page.layers) l.id == layer.id ? nextLayer : l],
    );
    _selectedIds
      ..clear()
      ..add(card.id);
    _applyPageChange(after, label: 'pin_excerpt');
    return card;
  }

  /// Connects 2+ selected cards in reading order with live auto-routing cubic
  /// Bézier connector arrows (skipping pairs already connected). Returns the
  /// number of new connectors created.
  int connectSelectedCards({ui.Color? color}) {
    if (!_requireWritable()) return 0;
    final page = _page;
    final layer = _editableLayer();
    if (page == null || layer == null || _selectedIds.length < 2) return 0;

    final cards = <CanvasElement>[];
    final connectors = <StrokeElement>[];
    final existingPairs = <String>{};
    for (final l in page.layers) {
      if (!l.visible) continue;
      for (final el in l.elements) {
        if (el is StrokeElement && el.isConnector) {
          connectors.add(el);
          existingPairs.add('${el.fromElementId}->${el.toElementId}');
        } else if (_selectedIds.contains(el.id) &&
            (el is TextElement || el is ImageElement || el is AttachmentElement)) {
          cards.add(el);
        }
      }
    }
    // Skip docked [[Book#pN]] captions paired with a selected visual image so
    // we connect card-to-card rather than image-to-its-own-caption.
    final captionPairs = detectVisualExcerptCaptionPairs(cards, connectors);
    final connectable = [
      for (final c in cards)
        if (!captionPairs.containsKey(c.id)) c,
    ];
    if (connectable.length < 2) return 0;
    final ordered = sortCardsInReadingOrder(connectable);
    final strokeColor = color ?? const ui.Color(0xFF9A5218);
    final created = <StrokeElement>[];
    for (var i = 0; i + 1 < ordered.length; i++) {
      final from = ordered[i];
      final to = ordered[i + 1];
      final key = '${from.id}->${to.id}';
      if (existingPairs.contains(key)) continue;
      existingPairs.add(key);
      created.add(
        StrokeElement(
          id: IdGenerator.next(),
          color: strokeColor,
          width: 2.2,
          opacity: 0.92,
          highlighter: false,
          brush: BrushKind.ballpoint,
          fromElementId: from.id,
          toElementId: to.id,
          points: buildConnectorArrowPoints(
            connectorElementBounds(from),
            connectorElementBounds(to),
          ),
        ),
      );
    }
    if (created.isEmpty) return 0;
    final nextLayer = layer.copyWith(elements: [...layer.elements, ...created]);
    final after = page.copyWith(
      layers: [for (final l in page.layers) l.id == layer.id ? nextLayer : l],
    );
    _applyPageChange(after, label: 'connect_cards');
    return created.length;
  }

  /// Auto-arranges 2+ selected cards into a clean layered Mindmap/DAG (when
  /// connected by arrows) or crisp masonry grid, automatically re-routing all
  /// live Bézier connector arrows in ONE atomic undoable step.
  int autoArrangeSelectedCards() {
    if (!_requireWritable()) return 0;
    _commitLiveGestures();
    final page = _page;
    if (page == null || _selectedIds.length < 2) return 0;
    final cards = <CanvasElement>[];
    final connectors = <StrokeElement>[];
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      for (final el in layer.elements) {
        if (el is StrokeElement && el.isConnector) {
          connectors.add(el);
        } else if (!layer.locked &&
            _selectedIds.contains(el.id) &&
            (el is TextElement || el is ImageElement || el is AttachmentElement)) {
          cards.add(el);
        }
      }
    }
    if (cards.length < 2) return 0;
    final pageBounds = _meta.isInfinite
        ? null
        : ui.Rect.fromLTWH(
            16.0,
            16.0,
            math.max(64.0, page.width - 32.0),
            math.max(64.0, page.height - 32.0),
          );
    final deltas = computeAutoArrangeDeltas(
      cards,
      connectors,
      pageBounds: pageBounds,
    );
    if (deltas.isEmpty) return 0;
    final byId = {for (final c in cards) c.id: c};
    final replacements = <String, CanvasElement>{
      for (final entry in deltas.entries)
        if (byId.containsKey(entry.key))
          entry.key: byId[entry.key]!.translated(entry.value),
    };
    if (replacements.isEmpty) return 0;
    _applyPageChange(
      _replaceElements(page, replacements),
      label: 'auto_arrange',
    );
    final captionPairs = detectVisualExcerptCaptionPairs(cards, connectors);
    return math.max(1, cards.length - captionPairs.length);
  }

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
  }) {
    if (!_requireWritable() || (newCards.isEmpty && newConnectors.isEmpty)) {
      return 0;
    }
    _commitLiveGestures();
    final page = _page;
    if (page == null) return 0;
    var layer = _editableLayer();
    if (layer == null) {
      for (final candidate in page.layers) {
        if (candidate.visible && !candidate.locked) {
          layer = candidate;
          break;
        }
      }
    }
    if (layer == null) return 0;
    // Place connectors beneath newly added cards so arrows emerge cleanly from
    // card edges without crossing text.
    final nextLayer = layer.copyWith(
      elements: [...layer.elements, ...newConnectors, ...newCards],
    );
    final after = page.copyWith(
      layers: [for (final l in page.layers) l.id == layer.id ? nextLayer : l],
    );
    _selectedIds.clear();
    _viewportFitGeneration++;
    _applyPageChange(after, label: 'synthesize_book_mindmap');
    return newCards.length;
  }

  ui.Color _mindmapInkColor() =>
      _paperTone.isDark ? const ui.Color(0xFFE8E6E1) : AppColors.ink;

  ui.Color _mindmapConnectorColor() =>
      _paperTone.isDark ? const ui.Color(0xFFD98A48) : const ui.Color(0xFFB4692A);

  PageLayer? _findWritableLayer(PageModel page) {
    final active = _editableLayer();
    if (active != null) return active;
    for (final candidate in page.layers) {
      if (candidate.visible && !candidate.locked) return candidate;
    }
    return null;
  }

  /// Spawns a connected Mindmap child card to the right of [parentId] (or the
  /// single selected card) with a live horizontal Bézier connector in 1 atomic
  /// Undo step, automatically unfolding the parent and entering inline editing!
  TextElement? addMindmapChildCard({
    String? parentId,
    String initialMarkdown = '',
    bool startInlineEdit = true,
  }) {
    if (!_requireWritable()) return null;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return null;
    final layer = _findWritableLayer(page);
    if (layer == null) return null;
    final targetId = parentId ?? singleSelectedElement?.id;
    if (targetId == null) return null;
    final parent = page.elementById(targetId);
    if (parent == null ||
        (parent is! TextElement &&
            parent is! ImageElement &&
            parent is! AttachmentElement)) {
      return null;
    }
    // Expand parent if folded so the new child is immediately visible!
    if (_foldedMindmapRoots.remove(parent.id)) {
      _invalidateMindmapFoldCache();
    }
    final hiddenIds = hiddenMindmapElementIds;
    const cardW = 244.0;
    const cardH = 64.0;
    final origin = computeNextChildCardOrigin(
      page,
      parent,
      cardWidth: cardW,
      cardHeight: cardH,
      hiddenIds: hiddenIds,
    );
    final child = TextElement(
      id: IdGenerator.next(),
      x: _meta.isInfinite
          ? origin.dx
          : origin.dx.clamp(24.0, math.max(24.0, page.width - cardW - 24.0)),
      y: _meta.isInfinite
          ? origin.dy
          : origin.dy.clamp(24.0, math.max(24.0, page.height - cardH - 24.0)),
      w: cardW,
      h: cardH,
      markdown: initialMarkdown,
      fontSize: 15.0,
      lineHeight: 1.42,
      color: _mindmapInkColor(),
      align: TextAlignment.left,
      opacity: 1.0,
      cardTint: _meta.isInfinite ? CardTint.paper : CardTint.none,
    );
    final connector = StrokeElement(
      id: IdGenerator.next(),
      color: _mindmapConnectorColor(),
      width: 2.2,
      opacity: 0.85,
      highlighter: false,
      points: buildConnectorArrowPoints(
        connectorElementBounds(parent),
        connectorElementBounds(child),
        forceHorizontal: true,
      ),
      fromElementId: parent.id,
      toElementId: child.id,
    );
    final nextLayer = layer.copyWith(
      elements: [...layer.elements, connector, child],
    );
    final after = page.copyWith(
      layers: [for (final l in page.layers) l.id == layer.id ? nextLayer : l],
    );
    _selectedIds
      ..clear()
      ..add(child.id);
    _applyPageChange(after, label: 'mindmap_add_child');
    if (startInlineEdit) {
      if (initialMarkdown.trim().isEmpty) {
        _ephemeralNewCardId = child.id;
        _ephemeralNewConnectorId = connector.id;
      }
      beginInlineEditText(child.id);
    }
    return child;
  }

  /// Spawns a sibling Mindmap card directly beneath [siblingId] (or the single
  /// selected card). If [siblingId] has a Mindmap parent, connects the new
  /// sibling from that same parent automatically!
  TextElement? addMindmapSiblingCard({
    String? siblingId,
    String initialMarkdown = '',
    bool startInlineEdit = true,
  }) {
    if (!_requireWritable()) return null;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return null;
    final layer = _findWritableLayer(page);
    if (layer == null) return null;
    final targetId = siblingId ?? singleSelectedElement?.id;
    if (targetId == null) return null;
    final sibling = page.elementById(targetId);
    if (sibling == null ||
        (sibling is! TextElement &&
            sibling is! ImageElement &&
            sibling is! AttachmentElement)) {
      return null;
    }
    final graph = _currentMindmapGraph();
    final parentId = graph?.primaryParentOf(sibling.id);
    final parentEl = parentId != null ? page.elementById(parentId) : null;

    final hiddenIds = hiddenMindmapElementIds;
    const cardW = 244.0;
    const cardH = 64.0;
    final origin = computeNextSiblingCardOrigin(
      page,
      sibling,
      cardWidth: cardW,
      cardHeight: cardH,
      hiddenIds: hiddenIds,
    );
    final nextCard = TextElement(
      id: IdGenerator.next(),
      x: _meta.isInfinite
          ? origin.dx
          : origin.dx.clamp(24.0, math.max(24.0, page.width - cardW - 24.0)),
      y: _meta.isInfinite
          ? origin.dy
          : origin.dy.clamp(24.0, math.max(24.0, page.height - cardH - 24.0)),
      w: cardW,
      h: cardH,
      markdown: initialMarkdown,
      fontSize: 15.0,
      lineHeight: 1.42,
      color: _mindmapInkColor(),
      align: TextAlignment.left,
      opacity: 1.0,
      cardTint: _meta.isInfinite ? CardTint.paper : CardTint.none,
    );
    StrokeElement? createdConnector;
    final added = <CanvasElement>[];
    if (parentEl != null) {
      createdConnector = StrokeElement(
        id: IdGenerator.next(),
        color: _mindmapConnectorColor(),
        width: 2.2,
        opacity: 0.85,
        highlighter: false,
        points: buildConnectorArrowPoints(
          connectorElementBounds(parentEl),
          connectorElementBounds(nextCard),
          forceHorizontal: true,
        ),
        fromElementId: parentEl.id,
        toElementId: nextCard.id,
      );
      added.add(createdConnector);
    }
    added.add(nextCard);
    final nextLayer = layer.copyWith(elements: [...layer.elements, ...added]);
    final after = page.copyWith(
      layers: [for (final l in page.layers) l.id == layer.id ? nextLayer : l],
    );
    _selectedIds
      ..clear()
      ..add(nextCard.id);
    _applyPageChange(after, label: 'mindmap_add_sibling');
    if (startInlineEdit) {
      if (initialMarkdown.trim().isEmpty) {
        _ephemeralNewCardId = nextCard.id;
        _ephemeralNewConnectorId = createdConnector?.id;
      }
      beginInlineEditText(nextCard.id);
    }
    return nextCard;
  }

  /// OneNote-style quick note container on Infinite Canvas: spawns a clean,
  /// borderless auto-growing Markdown container right at [worldPoint] and
  /// immediately focuses inline typing!
  TextElement? addQuickCanvasCard(
    ui.Offset worldPoint, {
    String initialMarkdown = '',
    bool startInlineEdit = true,
  }) {
    if (!_requireWritable() || !_meta.isInfinite) return null;
    if (!worldPoint.dx.isFinite || !worldPoint.dy.isFinite) return null;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return null;
    final layer = _findWritableLayer(page);
    if (layer == null) return null;
    const cardW = 340.0;
    const cardH = 60.0;
    final card = TextElement(
      id: IdGenerator.next(),
      x: worldPoint.dx - 16.0,
      y: worldPoint.dy - 22.0,
      w: cardW,
      h: cardH,
      markdown: initialMarkdown,
      fontSize: 15.5,
      lineHeight: 1.48,
      color: _mindmapInkColor(),
      align: TextAlignment.left,
      opacity: 1.0,
      cardTint: CardTint.none,
    );
    final nextLayer = layer.copyWith(elements: [...layer.elements, card]);
    final after = page.copyWith(
      layers: [for (final l in page.layers) l.id == layer.id ? nextLayer : l],
    );
    _selectedIds
      ..clear()
      ..add(card.id);
    _applyPageChange(after, label: 'quick_canvas_card');
    onElementCommitted?.call(_pageIndex, card.id);
    if (startInlineEdit) {
      if (initialMarkdown.trim().isEmpty) {
        _ephemeralNewCardId = card.id;
        _ephemeralNewConnectorId = null;
      }
      beginInlineEditText(card.id);
    }
    return card;
  }

  /// Selects [rootId] (or the single selected card) PLUS all of its currently
  /// visible Mindmap descendants so dragging moves the whole branch together!
  int selectMindmapBranch({String? rootId}) {
    if (_disposed) return 0;
    final page = _page;
    final graph = _currentMindmapGraph();
    if (page == null || graph == null) return 0;
    final targetId = rootId ?? singleSelectedElement?.id;
    if (targetId == null || !graph.cardsById.containsKey(targetId)) return 0;
    final hidden = hiddenMindmapElementIds;
    if (hidden.contains(targetId)) return 0;
    final editableIds = <String>{};
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) continue;
      for (final el in layer.elements) {
        editableIds.add(el.id);
      }
    }
    final branch = <String>{targetId};
    for (final d in graph.descendantsOf(targetId)) {
      if (!hidden.contains(d) && editableIds.contains(d)) {
        branch.add(d);
      }
    }
    _selectedIds
      ..clear()
      ..addAll(branch);
    _resetTransformState();
    _notify();
    return branch.length;
  }

  /// Re-lays out all visible connected Mindmap trees on the active Infinite
  /// Study Board into a crisp, zero-overlap left-to-right tree with horizontal
  /// Bézier connectors in 1 atomic Undoable step, and auto-fits the camera!
  int relayoutMindmapTree() {
    if (!_requireWritable() || !_meta.isInfinite) return 0;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return 0;
    final hidden = hiddenMindmapElementIds;
    final result = computeMindmapTreeRelayout(
      page,
      hiddenIds: hidden,
      foldedRoots: _foldedMindmapRoots,
      editableOnly: true,
    );
    if (result.nodeCount == 0 || result.isEmpty) return 0;

    final nextLayers = <PageLayer>[];
    var changed = false;
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) {
        nextLayers.add(layer);
        continue;
      }
      var layerChanged = false;
      final nextElements = <CanvasElement>[];
      for (final el in layer.elements) {
        final delta = result.cardDeltas[el.id];
        if (delta != null) {
          nextElements.add(el.translated(delta));
          layerChanged = true;
          changed = true;
          continue;
        }
        if (el is StrokeElement) {
          final rerouted = result.reroutedConnectors[el.id];
          if (rerouted != null) {
            nextElements.add(el.copyWith(points: rerouted));
            layerChanged = true;
            changed = true;
            continue;
          }
        }
        nextElements.add(el);
      }
      nextLayers.add(
        layerChanged ? layer.copyWith(elements: nextElements) : layer,
      );
    }
    if (!changed) return 0;
    final after = page.copyWith(layers: nextLayers);
    _viewportFitGeneration++;
    _applyPageChange(after, label: 'mindmap_relayout_tree');
    return result.nodeCount;
  }

  /// Builds a topologically sorted Markdown synthesis outline from the
  /// currently selected [TextElement] cards and any connector arrows between them.
  String buildSelectedCardsOutline() {
    final page = _page;
    if (page == null) return '';
    final cards = selectedTextElements;
    if (cards.isEmpty) return '';
    final connectors = <StrokeElement>[];
    for (final l in page.layers) {
      if (!l.visible) continue;
      for (final el in l.elements) {
        if (el is StrokeElement && el.isConnector) connectors.add(el);
      }
    }
    return synthesizeCardsToMarkdown(cards, connectors);
  }

  void copySelection() {
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return;
    _clipboard.clear();
    for (final layer in page.layers) {
      for (final element in layer.elements) {
        if (_selectedIds.contains(element.id)) _clipboard.add(element);
      }
    }
    _clipboardPageId = page.id;
    _notify();
  }

  void pasteClipboard() {
    if (!_requireWritable()) return;
    final page = _page;
    final layer = _editableLayer();
    if (page == null || layer == null || _clipboard.isEmpty) return;
    final samePage = _clipboardPageId == page.id;
    final idMap = <String, String>{};
    final clonedPairs = <({CanvasElement orig, CanvasElement cloned})>[];
    for (final item in _clipboard) {
      final moved = samePage ? item.translated(const ui.Offset(12, 12)) : item;
      final cloned = _cloneWithNewId(moved);
      idMap[item.id] = cloned.id;
      clonedPairs.add((orig: item, cloned: cloned));
    }
    // Rebind pasted connectors when both of their endpoint cards were pasted
    // together so duplicating a connected cluster keeps live auto-routing!
    final newElements = <CanvasElement>[
      for (final pair in clonedPairs)
        if (pair.orig is StrokeElement &&
            (pair.orig as StrokeElement).isConnector &&
            idMap.containsKey((pair.orig as StrokeElement).fromElementId) &&
            idMap.containsKey((pair.orig as StrokeElement).toElementId))
          (pair.cloned as StrokeElement).copyWith(
            fromElementId: idMap[(pair.orig as StrokeElement).fromElementId],
            toElementId: idMap[(pair.orig as StrokeElement).toElementId],
          )
        else
          pair.cloned,
    ];
    final newLayer = layer.copyWith(elements: [...layer.elements, ...newElements]);
    final after = page.copyWith(
      layers: [for (final l in page.layers) l.id == layer.id ? newLayer : l],
    );
    _selectedIds
      ..clear()
      ..addAll(newElements.map((e) => e.id));
    _applyPageChange(after, label: 'paste');
  }

  /// Pastes internal canvas elements if available, otherwise falls back to
  /// system clipboard text creating a cleanly sized [TextElement].
  Future<bool> pasteClipboardSmart({ui.Offset? center}) async {
    if (!_requireWritable()) return false;
    if (_clipboard.isNotEmpty) {
      pasteClipboard();
      return true;
    }
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (_disposed || readOnly) return false;
      final text = data?.text;
      if (text == null || text.trim().isEmpty) return false;
      addTextBox(
        text.trimRight(),
        center: center ?? ui.Offset.zero,
        infinite: _meta.isInfinite,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  void duplicateSelection() {
    if (!_requireWritable() || _selectedIds.isEmpty) return;
    copySelection();
    pasteClipboard();
  }

  void deleteSelection() {
    if (!_requireWritable()) return;
    _commitLiveGestures();
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return;
    // Cascade-delete unlocked connectors whose endpoint card is being removed
    // (undoable atomically in one history step alongside the deleted cards).
    final toRemove = Set<String>.of(_selectedIds);
    for (final layer in page.layers) {
      if (layer.locked) continue;
      for (final el in layer.elements) {
        if (el is StrokeElement &&
            el.isConnector &&
            (toRemove.contains(el.fromElementId) ||
                toRemove.contains(el.toElementId))) {
          toRemove.add(el.id);
        }
      }
    }
    final after = page.copyWith(
      layers: [
        for (final layer in page.layers)
          if (layer.elements.any((element) => toRemove.contains(element.id)))
            layer.copyWith(
              elements: [
                for (final element in layer.elements)
                  if (!toRemove.contains(element.id)) element,
              ],
            )
          else
            layer,
      ],
    );
    _selectedIds.clear();
    _resetTransformState();
    _applyPageChange(after, label: 'delete');
  }

  CanvasElement _cloneWithNewId(CanvasElement element) {
    switch (element) {
      case StrokeElement():
        return StrokeElement(
          id: IdGenerator.next(),
          color: element.color,
          width: element.width,
          opacity: element.opacity,
          highlighter: element.highlighter,
          brush: element.brush,
          points: element.points,
        );
      case TextElement():
        return TextElement(
          id: IdGenerator.next(),
          x: element.x,
          y: element.y,
          w: element.w,
          h: element.h,
          markdown: element.markdown,
          fontSize: element.fontSize,
          lineHeight: element.lineHeight,
          color: element.color,
          align: element.align,
          rotation: element.rotation,
          opacity: element.opacity,
        );
      case ImageElement():
        return ImageElement(
          id: IdGenerator.next(),
          x: element.x,
          y: element.y,
          w: element.w,
          h: element.h,
          assetId: element.assetId,
          cropLeft: element.cropLeft,
          cropTop: element.cropTop,
          cropRight: element.cropRight,
          cropBottom: element.cropBottom,
          rotation: element.rotation,
          flipH: element.flipH,
          flipV: element.flipV,
          opacity: element.opacity,
        );
      case AttachmentElement():
        return AttachmentElement(
          id: IdGenerator.next(),
          x: element.x,
          y: element.y,
          w: element.w,
          h: element.h,
          assetId: element.assetId,
          name: element.name,
          mime: element.mime,
          size: element.size,
          rotation: element.rotation,
          opacity: element.opacity,
        );
    }
  }

  // ---------------------------------------------------------------------------
  // Inserting and editing content
  // ---------------------------------------------------------------------------

  void addTextBox(String markdown, {required ui.Offset center, required bool infinite}) {
    if (!_requireWritable()) return;
    final page = _page;
    final layer = _editableLayer();
    if (page == null || layer == null || markdown.trim().isEmpty) return;
    final width = infinite ? 320.0 : (page.width * 0.55).clamp(180.0, 360.0).toDouble();
    const height = 160.0;
    final x = infinite ? center.dx - width / 2 : 64.0;
    final y = infinite ? center.dy - height / 2 : 90.0;
    final element = TextElement(
      id: IdGenerator.next(),
      x: x,
      y: y,
      w: width,
      h: height,
      markdown: markdown,
      fontSize: 16,
      lineHeight: 1.5,
      color: _penColor,
    );
    _addElement(layer, element, label: 'text');
    onElementCommitted?.call(_pageIndex, element.id);
  }

  PageLayer? _layerContainingElement(PageModel page, String id) {
    for (final layer in page.layers) {
      if (layer.elements.any((e) => e.id == id)) return layer;
    }
    return null;
  }

  void editTextElement(String id, String markdown) {
    if (!_requireWritable()) return;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return;
    final owner = _layerContainingElement(page, id);
    if (owner == null) return;
    if (!owner.visible) {
      _notice('layer_hidden');
      return;
    }
    if (owner.locked) {
      _notice('layer_locked');
      return;
    }
    final element = page.elementById(id);
    if (element is! TextElement) return;
    final newLayer = page.layers
        .map(
          (layer) => layer.elements.any((e) => e.id == id)
              ? layer.copyWith(
                  elements: [
                    for (final e in layer.elements)
                      if (e.id == id && e is TextElement)
                        e.copyWith(markdown: markdown)
                      else
                        e,
                  ],
                )
              : layer,
        )
        .toList();
    _applyPageChange(page.copyWith(layers: newLayer), label: 'text');
  }

  double? _finiteClamped(double? value, double min, double max) {
    if (value == null || !value.isFinite) return null;
    return value.clamp(min, max).toDouble();
  }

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
  }) {
    if (!_requireWritable()) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    CanvasElement? found;
    PageLayer? owner;
    for (final layer in page.layers) {
      for (final element in layer.elements) {
        if (element.id == id) {
          found = element;
          owner = layer;
          break;
        }
      }
      if (found != null) break;
    }
    final element = found;
    if (element is! TextElement || owner == null) return false;
    if (!owner.visible) {
      _notice('layer_hidden');
      return false;
    }
    if (owner.locked) {
      _notice('layer_locked');
      return false;
    }
    final nextFontSize =
        _finiteClamped(fontSize, 4.0, 200.0) ?? element.fontSize;
    final nextLineHeight =
        _finiteClamped(lineHeight, 1.0, 3.0) ?? element.lineHeight;
    final nextOpacity = _finiteClamped(opacity, 0.0, 1.0) ?? element.opacity;
    final nextColor = color ?? element.color;
    final nextAlign = align ?? element.align;
    final geometry = _repairedTextGeometry(element, page);
    final updated = element.copyWith(
      fontSize: nextFontSize,
      lineHeight: nextLineHeight,
      color: nextColor,
      align: nextAlign,
      opacity: nextOpacity,
      x: geometry.x,
      y: geometry.y,
      w: geometry.w,
      h: geometry.h,
    );
    final unchanged = updated.fontSize == element.fontSize &&
        updated.lineHeight == element.lineHeight &&
        updated.color == element.color &&
        updated.align == element.align &&
        updated.opacity == element.opacity &&
        updated.x == element.x &&
        updated.y == element.y &&
        updated.w == element.w &&
        updated.h == element.h &&
        updated.markdown == element.markdown;
    if (unchanged) return false;
    _applyPageChange(_replaceElements(page, {id: updated}), label: 'text');
    return true;
  }

  /// Explicitly resizes the text box [id] to fit its rendered Markdown
  /// content while keeping its position, width, Markdown and style fields.
  bool fitTextElementToContent(String id) {
    if (!_requireWritable()) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    CanvasElement? found;
    PageLayer? owner;
    for (final layer in page.layers) {
      for (final element in layer.elements) {
        if (element.id == id) {
          found = element;
          owner = layer;
          break;
        }
      }
      if (found != null) break;
    }
    final element = found;
    if (element is! TextElement || owner == null) return false;
    if (!owner.visible) {
      _notice('layer_hidden');
      return false;
    }
    if (owner.locked) {
      _notice('layer_locked');
      return false;
    }
    final base = _repairedTextGeometry(element, page);
    if (!base.w.isFinite || base.w <= 0) return false;
    final contentRect = cardTextContentRect(
      ui.Rect.fromLTWH(base.x, base.y, base.w, math.max(base.h, 40.0)),
      element.cardTint,
    );
    final padY = (math.max(base.h, 40.0) - contentRect.height).clamp(0.0, 24.0);
    final metrics = measureMarkdownText(
      markdown: element.markdown,
      maxWidth: math.max(24.0, contentRect.width),
      fontSize: element.fontSize,
      lineHeight: element.lineHeight,
      color: element.color,
      align: element.align,
      opacity: element.opacity,
    );
    if (!metrics.height.isFinite) return false;
    const minHeight = 24.0;
    var targetHeight = math.max(
      minHeight,
      (metrics.height + padY).ceilToDouble(),
    );
    final double minY;
    final double maxY;
    if (_meta.isInfinite) {
      minY = kInfiniteCanvasBounds.top;
      maxY = kInfiniteCanvasBounds.bottom;
    } else {
      minY = 0;
      maxY = page.height.isFinite && page.height > 0 ? page.height : 800.0;
    }
    if (base.y >= minY && base.y <= maxY) {
      final available = maxY - base.y;
      if (available >= minHeight) {
        targetHeight = targetHeight.clamp(minHeight, available).toDouble();
      }
    }
    if (!targetHeight.isFinite) return false;
    final geometry = _repairedTextGeometry(
      element.copyWith(
        x: base.x,
        y: base.y,
        w: base.w,
        h: targetHeight,
      ),
      page,
    );
    final updated = element.copyWith(
      x: geometry.x,
      y: geometry.y,
      w: geometry.w,
      h: geometry.h,
    );
    final unchanged = updated.x == element.x &&
        updated.y == element.y &&
        updated.w == element.w &&
        updated.h == element.h;
    if (unchanged) return false;
    _applyPageChange(_replaceElements(page, {id: updated}), label: 'text');
    return true;
  }

  void addBodyText(String markdown) {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null) return;
    if (_meta.isInfinite || isBookSourcePage) {
      _notice('body_no_book_source');
      return;
    }
    final trimmed = markdown;
    if (trimmed.isEmpty && page.body == null) return;
    final body = BodyText(
      markdown: trimmed,
      x: 48,
      y: 48,
      w: (page.width - 96).clamp(40.0, double.infinity).toDouble(),
      h: (page.height - 96).clamp(40.0, double.infinity).toDouble(),
      fontSize: page.body?.fontSize ?? 16,
      lineHeight: page.body?.lineHeight ?? 1.5,
      color: page.body?.color ?? const ui.Color(0xFF2B2A27),
      align: page.body?.align ?? TextAlignment.left,
      opacity: page.body?.opacity ?? 1,
    );
    _applyPageChange(
      page.copyWith(body: trimmed.isEmpty ? null : body),
      label: 'body',
    );
  }

  bool updateBodyStyle({
    double? fontSize,
    double? lineHeight,
    ui.Color? color,
    TextAlignment? align,
    double? opacity,
  }) {
    if (!_requireWritable()) return false;
    final initial = _page;
    if (initial == null) return false;
    if (_meta.isInfinite || (_meta.isBook && !initial.isNotePage)) {
      _notice('body_no_book_source');
      return false;
    }
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    if (_meta.isInfinite || isBookSourcePage) {
      _notice('body_no_book_source');
      return false;
    }
    final body = page.body;
    if (body == null) return false;
    final nextFontSize = _finiteClamped(fontSize, 4.0, 200.0) ?? body.fontSize;
    final nextLineHeight =
        _finiteClamped(lineHeight, 1.0, 3.0) ?? body.lineHeight;
    final nextOpacity = _finiteClamped(opacity, 0.0, 1.0) ?? body.opacity;
    final nextColor = color ?? body.color;
    final nextAlign = align ?? body.align;
    final updated = body.copyWith(
      fontSize: nextFontSize,
      lineHeight: nextLineHeight,
      color: nextColor,
      align: nextAlign,
      opacity: nextOpacity,
    );
    final unchanged = updated.fontSize == body.fontSize &&
        updated.lineHeight == body.lineHeight &&
        updated.color == body.color &&
        updated.align == body.align &&
        updated.opacity == body.opacity &&
        updated.markdown == body.markdown &&
        updated.x == body.x &&
        updated.y == body.y &&
        updated.w == body.w &&
        updated.h == body.h;
    if (unchanged) return false;
    _applyPageChange(page.copyWith(body: updated), label: 'body');
    return true;
  }

  void addImageElement({
    required String assetId,
    required double aspectRatio,
    required ui.Offset center,
    required bool infinite,
  }) {
    if (!_requireWritable()) return;
    final page = _page;
    final layer = _editableLayer();
    if (page == null || layer == null) return;
    final safeAspect = aspectRatio > 0 ? aspectRatio : 1.0;
    final width = infinite ? 320.0 : (page.width * 0.55).clamp(140.0, 380.0).toDouble();
    final height = width / safeAspect;
    final x = infinite ? center.dx - width / 2 : (page.width - width) / 2;
    final y = infinite ? center.dy - height / 2 : 80.0;
    final element = ImageElement(
      id: IdGenerator.next(),
      x: x,
      y: y,
      w: width,
      h: height,
      assetId: assetId,
    );
    _addElement(layer, element, label: 'image');
  }

  void updateImageElement(
    String id, {
    double? cropLeft,
    double? cropTop,
    double? cropRight,
    double? cropBottom,
    num? rotation,
    bool? flipH,
    bool? flipV,
  }) {
    if (!_requireWritable()) return;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return;
    final owner = _layerContainingElement(page, id);
    if (owner == null) return;
    if (!owner.visible) {
      _notice('layer_hidden');
      return;
    }
    if (owner.locked) {
      _notice('layer_locked');
      return;
    }
    final existing = page.elementById(id);
    if (existing is! ImageElement) return;
    final updated = existing.copyWith(
      cropLeft: cropLeft,
      cropTop: cropTop,
      cropRight: cropRight,
      cropBottom: cropBottom,
      rotation: rotation?.toDouble(),
      flipH: flipH,
      flipV: flipV,
    );
    _applyPageChange(_replaceElements(page, {id: updated}), label: 'image');
  }

  void addAttachmentElement({
    required AssetInfo asset,
    required ui.Offset center,
    required bool infinite,
  }) {
    if (!_requireWritable()) return;
    final page = _page;
    final layer = _editableLayer();
    if (page == null || layer == null) return;
    const width = 260.0;
    const height = 54.0;
    final x = infinite ? center.dx - width / 2 : 64.0;
    final y = infinite ? center.dy - height / 2 : 120.0;
    final element = AttachmentElement(
      id: IdGenerator.next(),
      x: x,
      y: y,
      w: width,
      h: height,
      assetId: asset.id,
      name: asset.name,
      mime: asset.mime,
      size: asset.size,
    );
    _addElement(layer, element, label: 'attachment');
  }

  void _addElement(
    PageLayer layer,
    CanvasElement element, {
    required String label,
    bool selectAfterAdd = true,
  }) {
    final page = _page;
    if (page == null) return;
    final newLayer = layer.copyWith(elements: [...layer.elements, element]);
    final after = page.copyWith(
      layers: [for (final l in page.layers) l.id == layer.id ? newLayer : l],
    );
    _selectedIds.clear();
    if (selectAfterAdd) _selectedIds.add(element.id);
    _applyPageChange(after, label: label);
  }

  /// Guarded asset upload entry point for editor UI callers. Returns null when
  /// the controller is read-only/disposed or the upload finished after dispose
  /// (in which case the created asset is removed again when unreferenced).
  Future<AssetInfo?> addAssetFromFile(
    String sourcePath, {
    String kind = 'attachment',
    String? name,
    String? mime,
  }) async {
    if (!_requireWritable()) return null;
    final asset = await repository.addAssetFromFile(
      documentId,
      sourcePath,
      kind: kind,
      name: name,
      mime: mime,
    );
    if (_disposed) {
      try {
        repository.deleteAsset(documentId, asset.id);
      } catch (_) {
        // Best effort cleanup; the document may already be gone.
      }
      return null;
    }
    return asset;
  }

  Future<void> openAttachment(AttachmentElement element) =>
      openAsset(element.assetId, element.name, mime: element.mime);

  Future<void> openAsset(String assetId, String name, {String mime = 'application/octet-stream'}) async {
    if (_disposed) return;
    final safeName = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    final fileName =
        safeName.isEmpty || safeName == '.' || safeName == '..'
            ? 'asset'
            : safeName;
    final baseDir = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}meowo-open'
      '${Platform.pathSeparator}$documentId',
    );
    await baseDir.create(recursive: true);
    if (_disposed) return;
    final dir = Directory(
      '${baseDir.path}${Platform.pathSeparator}${IdGenerator.next()}',
    );
    protectOpenTempPath(dir.path);
    await dir.create(recursive: true);
    if (_disposed) return;
    final path = '${dir.path}${Platform.pathSeparator}$fileName';
    final extracted = await repository.extractAssetAsync(documentId, assetId, path);
    if (_disposed) return;
    await openFileWithSystem(
      path: extracted.path.isNotEmpty ? extracted.path : path,
      mime: mime,
    );
  }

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

  void addLayer() {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null) return;
    if (page.layers.length >= 5) {
      _notice('layer_limit');
      return;
    }
    final layer = PageLayer(
      id: IdGenerator.next(),
      index: page.layers.length,
      name: '',
      visible: true,
      locked: false,
      opacity: 1,
      elements: const [],
    );
    _activeLayerId = layer.id;
    _applyPageChange(
      page.copyWith(layers: [...page.layers, layer]),
      label: 'layer',
    );
  }

  void deleteLayer(String id) {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null) return;
    if (page.layers.length <= 1) {
      _notice('layer_minimum');
      return;
    }
    final removedLayer = page.layerById(id);
    if (removedLayer == null) return;
    final removedIds = {for (final el in removedLayer.elements) el.id};
    final remaining = [
      for (final layer in page.layers)
        if (layer.id != id)
          layer.locked
              ? layer
              : layer.copyWith(
                  elements: [
                    for (final el in layer.elements)
                      if (!(el is StrokeElement &&
                          el.isConnector &&
                          (removedIds.contains(el.fromElementId) ||
                              removedIds.contains(el.toElementId))))
                        el,
                  ],
                ),
    ];
    final reindexed = [
      for (var i = 0; i < remaining.length; i++) remaining[i].copyWith(index: i),
    ];
    if (_activeLayerId == id) {
      final oldIndex = page.layers.indexWhere((layer) => layer.id == id);
      final nextIndex = oldIndex.clamp(0, reindexed.length - 1).toInt();
      _activeLayerId = reindexed[nextIndex].id;
    }
    _applyPageChange(page.copyWith(layers: reindexed), label: 'layer');
  }

  void renameLayer(String id, String name) {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null) return;
    if (page.layerById(id) == null) return;
    final trimmed = name.trim();
    final layers = [
      for (final layer in page.layers)
        if (layer.id == id) layer.copyWith(name: trimmed) else layer,
    ];
    _applyPageChange(page.copyWith(layers: layers), label: 'layer');
  }

  void setLayerVisibility(String id, bool visible) {
    _updateLayer(id, (layer) => layer.copyWith(visible: visible));
  }

  void setLayerLocked(String id, bool locked) {
    _updateLayer(id, (layer) => layer.copyWith(locked: locked));
  }

  void setLayerOpacity(String id, double opacity) {
    _updateLayer(id, (layer) => layer.copyWith(opacity: opacity.clamp(0.0, 1.0).toDouble()));
  }

  void moveLayer(String id, int delta) {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null) return;
    final index = page.layers.indexWhere((layer) => layer.id == id);
    final target = index + delta;
    if (index < 0 || target < 0 || target >= page.layers.length) return;
    final layers = List<PageLayer>.from(page.layers);
    final layer = layers.removeAt(index);
    layers.insert(target, layer);
    final reindexed = [
      for (var i = 0; i < layers.length; i++) layers[i].copyWith(index: i),
    ];
    _applyPageChange(page.copyWith(layers: reindexed), label: 'layer');
  }

  void _updateLayer(String id, PageLayer Function(PageLayer) update) {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null || page.layerById(id) == null) return;
    final layers = [
      for (final layer in page.layers) layer.id == id ? update(layer) : layer,
    ];
    _applyPageChange(page.copyWith(layers: layers), label: 'layer');
  }

  // ---------------------------------------------------------------------------
  // Metadata and brushes
  // ---------------------------------------------------------------------------

  Future<void> rename(String title) async {
    if (!_requireWritable()) return;
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    final result = repository.renameDocument(documentId, trimmed);
    if (_disposed) return;
    _meta = _meta.copyWith(title: result.title, updatedAt: result.updatedAt);
    onDocumentChanged?.call(_meta);
    _notify();
  }

  Future<void> setPressureCurve(bool highlighter, List<ui.Offset> curve) async {
    if (!_requireWritable()) return;
    final normalized = normalizePressureCurve(curve);
    final brushes = highlighter
        ? _meta.brushes.copyWith(highlighterCurve: normalized)
        : _meta.brushes.copyWith(penCurve: normalized);
    _meta = _meta.copyWith(brushes: brushes);
    _pending.brushes = brushes;
    _scheduleSave();
    onDocumentChanged?.call(_meta);
    _notify();
  }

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
  void reloadCurrentPageFromDisk() {
    if (_disposed || _pending.isNotEmpty || _page == null) return;
    try {
      final fresh = repository.getPage(documentId, pageIndex: _pageIndex);
      _pageCache.clear();
      _pageCache[fresh.id] = fresh;
      _page = fresh;
      _updateSummaryForPage(fresh);
      _assetIdsPage = null;
      _inlineEditingElementId = null;
      _selectedIds.clear();
      _thumbnails.clear();
      _undoStack.clear();
      _redoStack.clear();
      _undoBytes = 0;
      _notify();
    } catch (_) {
      // Best-effort refresh; keep existing page if disk reload fails.
    }
  }

  // ---------------------------------------------------------------------------
  // Page structure
  // ---------------------------------------------------------------------------

  void _applyStructure({
    required List<PageSummary> beforePages,
    required List<PageSummary> afterPages,
    required int beforeIndex,
    required int afterIndex,
    required PageModel beforePage,
    required PageModel afterPage,
    required String? beforeActiveLayer,
    required String? afterActiveLayer,
    required SaveBatch forwardBatch,
    required SaveBatch backwardBatch,
    required String label,
    required int weight,
  }) {
    if (_disposed) return;
    _commitLiveGestures();
    final beforeIds = {for (final page in beforePages) page.id};
    final afterIds = {for (final page in afterPages) page.id};
    final affectedThumbnailIds = <String>{
      ...beforeIds.difference(afterIds),
      ...afterIds.difference(beforeIds),
    };
    _pages
      ..clear()
      ..addAll(afterPages);
    final normalizedAfterPage = _normalizedIndex(afterPage, afterIndex);
    _cachePage(normalizedAfterPage);
    _page = normalizedAfterPage;
    _pageIndex = afterIndex;
    _activeLayerId = afterActiveLayer;
    _selectedIds.clear();
    _foldedMindmapRoots.clear();
    _invalidateMindmapFoldCache();
    _ephemeralNewCardId = null;
    _ephemeralNewConnectorId = null;
    _clearTextSelectionState();
    _resetTransformState();
    _resetEraseState();
    _pending.absorb(forwardBatch);
    _pruneJumpBackStack();
    var removedByForward = _pruneOrphanBookmarksBestEffort();
    _thumbnails.invalidateKeys(affectedThumbnailIds);
    _schedulePageResources(afterPage);
    _scheduleReaderData();
    _persistReadingPositionBestEffort();
    _scheduleSave();
    List<({int index, BookmarkEntry entry})> removedByUndo = const [];
    _pushHistory(
      _HistoryEntry(
        label: label,
        weight: weight,
        undo: () {
          if (_disposed) return;
          _pages
            ..clear()
            ..addAll(beforePages);
          _pending.absorb(backwardBatch);
          _restorePrunedBookmarks(removedByForward);
          removedByUndo = _pruneOrphanBookmarksBestEffort();
          if (_page?.id == afterPage.id ||
              _page == null ||
              !_pages.any((p) => p.id == _page!.id)) {
            final normalized = _normalizedIndex(beforePage, beforeIndex);
            _cachePage(normalized);
            _page = normalized;
            _pageIndex = beforeIndex;
            _activeLayerId = beforeActiveLayer;
            _selectedIds.clear();
            _clearTextSelectionState();
            _resetTransformState();
            _schedulePageResources(beforePage);
            _scheduleReaderData();
          } else {
            final id = _page!.id;
            final idx = _pages.indexWhere((p) => p.id == id);
            if (idx >= 0) _pageIndex = idx;
          }
          _persistReadingPositionBestEffort();
          _thumbnails.invalidateKeys(affectedThumbnailIds);
          _scheduleSave();
        },
        redo: () {
          if (_disposed) return;
          _pages
            ..clear()
            ..addAll(afterPages);
          _pending.absorb(forwardBatch);
          _restorePrunedBookmarks(removedByUndo);
          removedByForward = _pruneOrphanBookmarksBestEffort();
          if (_page?.id == beforePage.id ||
              _page == null ||
              !_pages.any((p) => p.id == _page!.id)) {
            final normalized = _normalizedIndex(afterPage, afterIndex);
            _cachePage(normalized);
            _page = normalized;
            _pageIndex = afterIndex;
            _activeLayerId = afterActiveLayer;
            _selectedIds.clear();
            _clearTextSelectionState();
            _resetTransformState();
            _schedulePageResources(afterPage);
            _scheduleReaderData();
          } else {
            final id = _page!.id;
            final idx = _pages.indexWhere((p) => p.id == id);
            if (idx >= 0) _pageIndex = idx;
          }
          _persistReadingPositionBestEffort();
          _thumbnails.invalidateKeys(affectedThumbnailIds);
          _scheduleSave();
        },
      ),
    );
    _notify();
  }

  static List<PageSummary> _reindex(List<PageSummary> pages) => [
    for (var i = 0; i < pages.length; i++) pages[i].copyWith(index: i),
  ];

  bool _sameBookSourceOrder(List<PageSummary> a, List<PageSummary> b) {
    final before = [for (final page in a) if (!page.isNotePage) page.id];
    final after = [for (final page in b) if (!page.isNotePage) page.id];
    if (before.length != after.length) return false;
    for (var i = 0; i < before.length; i++) {
      if (before[i] != after[i]) return false;
    }
    return true;
  }

  bool canReorderPage(int index) {
    if (_disposed || readOnly) return false;
    if (_pages.length < 2) return false;
    if (index < 0 || index >= _pages.length) return false;
    if (_meta.isBook && !_pages[index].isNotePage) return false;
    return true;
  }

  void _applyPagesAfterReorder() {
    final current = _page;
    if (current == null) return;
    final index = _pages.indexWhere((page) => page.id == current.id);
    if (index < 0) return;
    final normalized = _normalizedIndex(current, index);
    _cachePage(normalized);
    _page = normalized;
    _pageIndex = index;
    _clearTextSelectionState();
    final active = _activeLayerId;
    if (active == null || normalized.layerById(active) == null) {
      _activeLayerId = normalized.layers.isEmpty ? null : normalized.layers.first.id;
    }
  }

  void _restoreReorder(List<PageSummary> pages, SaveBatch batch) {
    if (_disposed) return;
    _pages
      ..clear()
      ..addAll(pages);
    _pending.absorb(batch);
    _applyPagesAfterReorder();
    _pruneSelection();
    _persistReadingPositionBestEffort();
    _scheduleSave();
  }

  bool reorderPage(int from, int to) {
    if (!_requireWritable()) return false;
    if (_pages.length < 2) return false;
    if (from < 0 ||
        from >= _pages.length ||
        to < 0 ||
        to >= _pages.length ||
        from == to) {
      return false;
    }
    if (_meta.isBook && !_pages[from].isNotePage) return false;
    _commitLiveGestures();
    final beforePages = List<PageSummary>.from(_pages);
    final moving = beforePages[from];
    final rearranged = List<PageSummary>.from(beforePages);
    rearranged.removeAt(from);
    rearranged.insert(to, moving);
    final afterPages = _reindex(rearranged);
    if (_meta.isBook && !_sameBookSourceOrder(beforePages, afterPages)) {
      return false;
    }
    final forward = SaveBatch()
      ..setPageOrder([for (final page in afterPages) page.id]);
    final backward = SaveBatch()
      ..setPageOrder([for (final page in beforePages) page.id]);
    _pages
      ..clear()
      ..addAll(afterPages);
    _applyPagesAfterReorder();
    _pending.absorb(forward);
    _pushHistory(
      _HistoryEntry(
        label: 'page_reorder',
        weight: 512 + _pages.length * 16,
        undo: () => _restoreReorder(beforePages, backward),
        redo: () => _restoreReorder(afterPages, forward),
      ),
    );
    _persistReadingPositionBestEffort();
    _scheduleSave();
    _notify();
    return true;
  }

  bool setPageMargins(PageMargins margins) {
    if (!_requireWritable()) return false;
    if (_meta.isInfinite) return false;
    final initial = _page;
    if (initial == null) return false;
    if (initial.margins == margins) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    if (page.margins == margins) return false;
    _applyPageChange(
      page.copyWith(margins: margins),
      label: 'page_margins',
    );
    return true;
  }

  bool setPageBackground(PageBackground background) {
    if (!_requireWritable()) return false;
    final initial = _page;
    if (initial == null) return false;
    if (_meta.isBook && !initial.isNotePage) {
      _notice('book_source_immutable');
      return false;
    }
    if (initial.background == background) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    if (_meta.isBook && !page.isNotePage) {
      _notice('book_source_immutable');
      return false;
    }
    if (page.background == background) return false;
    _applyPageChange(
      page.copyWith(background: background),
      label: 'page_background',
    );
    return true;
  }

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

  bool renamePage(int index, String rawTitle) {
    if (_disposed || !_requireWritable()) return false;
    if (index < 0 || index >= _pages.length) return false;
    final summary = _pages[index];
    if (_meta.isBook && !summary.isNotePage) {
      _notice('book_source_immutable');
      return false;
    }
    final cleaned = cleanPageTitle(rawTitle);
    if (summary.title == cleaned) return false;
    if (index == _pageIndex && _page != null) {
      final current = _page!;
      if (current.title == cleaned) return false;
      _applyPageChange(current.copyWith(title: cleaned), label: 'page_rename');
      return true;
    }
    _commitLiveGestures();
    final PageModel before;
    try {
      before = _normalizedIndex(_pageModelFor(summary), index);
    } catch (_) {
      _notice('page_load_failed');
      return false;
    }
    final after = before.copyWith(title: cleaned);
    final batch = diffPage(before, after);
    if (batch.isEmpty) return false;
    final weight = estimateDiffWeight(before, after);
    void applyTitleSnapshot(PageModel target, PageModel other) {
      if (_disposed) return;
      final idx = _pages.indexWhere((s) => s.id == target.id);
      final normalizedTarget = idx >= 0 ? _normalizedIndex(target, idx) : target;
      final normalizedOther = idx >= 0 ? _normalizedIndex(other, idx) : other;
      _cachePage(normalizedTarget);
      if (_page?.id == normalizedTarget.id) _page = normalizedTarget;
      _updateSummaryForPage(normalizedTarget);
      _pending.absorb(diffPage(normalizedOther, normalizedTarget));
      _scheduleSave();
      _notify();
    }
    _pushHistory(
      _HistoryEntry(
        label: 'page_rename',
        weight: weight,
        undo: () => applyTitleSnapshot(before, after),
        redo: () => applyTitleSnapshot(after, before),
      ),
    );
    _cachePage(after);
    if (_page?.id == after.id) _page = after;
    _updateSummaryForPage(after);
    _pending.absorb(batch);
    _scheduleSave();
    _notify();
    return true;
  }

  void _applyPageInsertion({
    required List<PageSummary> beforePages,
    required int beforeIndex,
    required PageModel beforePage,
    required String? beforeActive,
    required PageModel newPage,
    required String? afterActive,
    required int weight,
  }) {
    final insertIndex = beforeIndex + 1;
    final afterList = List<PageSummary>.from(_pages)
      ..insert(insertIndex, newPage.summary);
    final afterPages = _reindex(afterList);
    final forward = pageStructureBatch(
      order: afterPages,
      upsertPages: [newPage],
    );
    final backward = pageStructureBatch(
      order: beforePages,
      deletePages: [newPage.id],
      deletePageLayers: {
        newPage.id: [for (final layer in newPage.layers) layer.id],
      },
    );
    _applyStructure(
      beforePages: beforePages,
      afterPages: afterPages,
      beforeIndex: beforeIndex,
      afterIndex: insertIndex,
      beforePage: beforePage,
      afterPage: newPage,
      beforeActiveLayer: beforeActive,
      afterActiveLayer: afterActive,
      forwardBatch: forward,
      backwardBatch: backward,
      label: 'page',
      weight: weight,
    );
  }

  bool addPageAfterCurrent({PageBackground? background}) {
    if (!_requireWritable()) return false;
    if (_page == null) return false;
    if (!_meta.isBook && _pages.length >= 500) {
      _notice('page_limit');
      return false;
    }
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final beforePages = List<PageSummary>.from(_pages);
    final beforeIndex = _pageIndex;
    final beforePage = page;
    final beforeActive = _activeLayerId;
    final insertIndex = _pageIndex + 1;
    final layerId = IdGenerator.next();
    final pageBackground =
        background ?? (_meta.isBook ? PageBackground.blank : _meta.paper.background);
    final newPage = PageModel(
      id: IdGenerator.next(),
      index: insertIndex,
      width: page.width,
      height: page.height,
      background: pageBackground,
      isNotePage: _meta.isBook,
      sourceIndex: null,
      sourceAssetId: null,
      body: null,
      layers: [
        PageLayer(
          id: layerId,
          index: 0,
          name: '',
          visible: true,
          locked: false,
          opacity: 1,
          elements: const [],
        ),
      ],
    );
    _applyPageInsertion(
      beforePages: beforePages,
      beforeIndex: beforeIndex,
      beforePage: beforePage,
      beforeActive: beforeActive,
      newPage: newPage,
      afterActive: layerId,
      weight: 4096,
    );
    return true;
  }

  bool duplicateCurrentPage() {
    if (!_requireWritable()) return false;
    final current = _page;
    if (current == null) return false;
    if (_meta.isBook && !current.isNotePage) {
      _notice('book_source_immutable');
      return false;
    }
    if (!_meta.isBook && _pages.length >= 500) {
      _notice('page_limit');
      return false;
    }
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final beforePages = List<PageSummary>.from(_pages);
    final beforeIndex = _pageIndex;
    final beforePage = page;
    final beforeActive = _activeLayerId;
    final insertIndex = _pageIndex + 1;
    final newPage = PageModel(
      id: IdGenerator.next(),
      index: insertIndex,
      width: page.width,
      height: page.height,
      background: page.background,
      isNotePage: page.isNotePage,
      sourceIndex: null,
      sourceAssetId: null,
      body: page.body,
      textContent: page.textContent,
      margins: page.margins,
      title: page.title,
      layers: [
        for (final layer in page.layers)
          PageLayer(
            id: IdGenerator.next(),
            index: layer.index,
            name: layer.name,
            visible: layer.visible,
            locked: layer.locked,
            opacity: layer.opacity,
            elements: [for (final element in layer.elements) _cloneWithNewId(element)],
          ),
      ],
    );
    _applyPageInsertion(
      beforePages: beforePages,
      beforeIndex: beforeIndex,
      beforePage: beforePage,
      beforeActive: beforeActive,
      newPage: newPage,
      afterActive: newPage.layers.isEmpty ? null : newPage.layers.first.id,
      weight: estimateDiffWeight(
        PageModel(
          id: page.id,
          index: page.index,
          width: page.width,
          height: page.height,
          background: page.background,
          isNotePage: page.isNotePage,
          sourceIndex: page.sourceIndex,
          sourceAssetId: page.sourceAssetId,
          body: null,
          layers: const [],
        ),
        newPage,
      ),
    );
    return true;
  }

  bool deleteCurrentPage() {
    if (!_requireWritable()) return false;
    final current = _page;
    if (current == null) return false;
    if (_pages.length <= 1) {
      _notice('page_minimum');
      return false;
    }
    if (_meta.isBook && !current.isNotePage) {
      _notice('book_source_immutable');
      return false;
    }
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final beforePages = List<PageSummary>.from(_pages);
    final beforeIndex = _pageIndex;
    final beforeActive = _activeLayerId;
    final remaining = List<PageSummary>.from(_pages)..removeAt(_pageIndex);
    final afterPages = _reindex(remaining);
    final neighborIndex = _pageIndex.clamp(0, afterPages.length - 1).toInt();
    final PageModel neighborModel;
    try {
      neighborModel = _pageModelFor(afterPages[neighborIndex]);
    } catch (_) {
      _notice('page_load_failed');
      return false;
    }
    final neighborActive = neighborModel.layers.isEmpty ? null : neighborModel.layers.first.id;
    final forward = pageStructureBatch(
      order: afterPages,
      deletePages: [page.id],
      deletePageLayers: {
        page.id: [for (final layer in page.layers) layer.id],
      },
    );
    final backward = pageStructureBatch(order: beforePages, upsertPages: [page]);
    _applyStructure(
      beforePages: beforePages,
      afterPages: afterPages,
      beforeIndex: beforeIndex,
      afterIndex: neighborIndex,
      beforePage: page,
      afterPage: neighborModel,
      beforeActiveLayer: beforeActive,
      afterActiveLayer: neighborActive,
      forwardBatch: forward,
      backwardBatch: backward,
      label: 'page',
      weight: 4096 + estimateDiffWeight(
        PageModel(
          id: page.id,
          index: page.index,
          width: page.width,
          height: page.height,
          background: page.background,
          isNotePage: page.isNotePage,
          sourceIndex: page.sourceIndex,
          sourceAssetId: page.sourceAssetId,
          body: null,
          layers: const [],
        ),
        page,
      ),
    );
    return true;
  }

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


