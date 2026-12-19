import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../../core/ids.dart';
import '../../core/models.dart';
import '../../data/repository.dart';
import '../../data/save_batch.dart';
import '../../platform/export_target.dart';
import '../../ui/theme.dart';
import 'asset_cache.dart';
import 'book_vector.dart';
import 'ink_geometry.dart';
import 'page_render.dart';
import 'page_thumbnail_cache.dart';

enum EditorTool { pen, highlighter, eraser, select, hand }

enum SaveStatus { saved, saving, failed }

enum EraserMode { pixel, stroke }

class _HistoryEntry {
  _HistoryEntry({required this.label, required this.weight, required this.undo, required this.redo});
  final String label;
  final int weight;
  final VoidCallback undo;
  final VoidCallback redo;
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
  final BookVectorCache _vectors = BookVectorCache();

  DocumentMeta _meta;
  PageModel? _page;
  int _pageIndex = 0;
  bool _loading = true;
  String? _loadError;

  EditorTool _tool = EditorTool.pen;
  ui.Color _penColor = AppColors.ink;
  double _penWidth = 2.5;
  ui.Color _highlighterColor = AppColors.highlighterPalette.first;
  double _highlighterWidth = 14;
  EraserMode _eraserMode = EraserMode.pixel;
  bool _eraseAllLayers = false;
  bool _lassoRectangle = false;
  String? _activeLayerId;

  final Set<String> _selectedIds = {};
  final List<CanvasElement> _clipboard = [];
  String? _clipboardPageId;

  PageModel? _transformBeforePage;
  Map<String, CanvasElement> _transformOriginals = {};
  ui.Rect? _transformStartBounds;

  PageModel? _eraseBeforePage;
  bool _eraseChanged = false;
  bool _eraseNotified = false;

  SaveBatch _pending = SaveBatch();
  Timer? _saveTimer;
  Timer? _maxSaveTimer;
  SaveStatus _saveStatus = SaveStatus.saved;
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

  int _vectorGeneration = 0;
  bool _disposed = false;
  final ValueNotifier<String?> notice = ValueNotifier<String?>(null);

  // Getters.
  DocumentMeta get meta => _meta;
  String get documentId => _meta.id;
  DocumentKind get kind => _meta.kind;
  PageModel? get page => _page;
  int get pageIndex => _pageIndex;
  bool get loading => _loading;
  String? get loadError => _loadError;
  EditorTool get tool => _tool;
  ui.Color get penColor => _penColor;
  double get penWidth => _penWidth;
  ui.Color get highlighterColor => _highlighterColor;
  double get highlighterWidth => _highlighterWidth;
  EraserMode get eraserMode => _eraserMode;
  bool get eraseAllLayers => _eraseAllLayers;
  bool get lassoRectangle => _lassoRectangle;
  String? get activeLayerId => _activeLayerId;
  SaveStatus get saveStatus => _saveStatus;
  String? get saveError => _saveError;
  bool get hasUnsavedChanges => _pending.isNotEmpty;
  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;
  bool get hasSelection => _selectedIds.isNotEmpty;
  bool get isDisposed => _disposed;
  Set<String> get selectedIds => UnmodifiableSetView(_selectedIds);
  List<CanvasElement> get clipboard => List.unmodifiable(_clipboard);
  bool get canPaste => _clipboard.isNotEmpty;
  BookVectorPage? get currentVector => _page == null ? null : _vectors[_page!.id];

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

  CanvasElement? get singleSelectedElement {
    if (_selectedIds.length != 1 || _page == null) return null;
    return _page!.elementById(_selectedIds.first);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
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
    try {
      _setPageModelFromSource(0);
      _loading = false;
    } catch (error) {
      _loading = false;
      _loadError = error.toString();
    }
    _notify();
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
    final previousActive = _activeLayerId;
    if (previousActive == null || model.layerById(previousActive) == null) {
      _activeLayerId = model.layers.isEmpty ? null : model.layers.first.id;
    }
    _selectedIds.clear();
    _resetTransformState();
    _resetEraseState();
    _schedulePageResources(model);
  }

  void _schedulePageResources(PageModel page, {bool includeVector = true}) {
    final ids = _assetIdsFor(page);
    assetCache.retain(ids);
    unawaited(assetCache.loadMany(ids));
    if (includeVector) unawaited(_loadVectorFor(page));
  }

  void _commitLiveGestures() {
    if (_disposed) return;
    if (_eraseBeforePage != null) {
      eraseEnd();
    }
    if (_transformBeforePage != null) {
      endSelectionTransform();
    }
  }

  Set<String> _assetIdsFor(PageModel page) {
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
    return ids;
  }

  Future<void> _loadVectorFor(PageModel page) async {
    final book = _meta.book;
    final sourceIndex = page.sourceIndex;
    final eligible =
        book != null &&
        book.supportsVector &&
        !page.isNotePage &&
        sourceIndex != null &&
        sourceIndex >= 0 &&
        sourceIndex < book.pageCount;
    if (!eligible) {
      _vectorGeneration++;
      _vectors.retain(const {});
      return;
    }
    final generation = ++_vectorGeneration;
    final key = page.id;
    _vectors.retain({key});
    if (_vectors[key] != null) {
      _notify();
      return;
    }
    try {
      final result = await repository.renderBookPagesSvg(documentId, [sourceIndex]);
      if (_disposed || generation != _vectorGeneration || _page?.id != key) return;
      final svg = result[sourceIndex];
      if (svg == null) {
        _vectors.markUnavailable(key);
        return;
      }
      final loaded = await _vectors.load(key, svg);
      if (_disposed || generation != _vectorGeneration || _page?.id != key) return;
      if (loaded == null) _vectors.markUnavailable(key);
      _notify();
    } catch (_) {
      if (!_disposed && generation == _vectorGeneration && _page?.id == key) {
        _vectors.markUnavailable(key);
        _notify();
      }
    }
  }

  Future<void> goToPage(int index) async {
    if (_disposed || index < 0 || index >= _pages.length || index == _pageIndex) return;
    _commitLiveGestures();
    final saved = await flush();
    if (!saved || _disposed) return;
    try {
      _setPageModelFromSource(index);
    } catch (error) {
      _notice('page_load_failed');
      return;
    }
    _notify();
  }

  Future<void> turnPage(int delta) async {
    if (_meta.isInfinite) return;
    await goToPage(_pageIndex + delta);
  }

  Future<Map<String, ui.Image>> loadImagesForPage(PageModel page) =>
      assetCache.loadMany(_assetIdsFor(page));

  /// Like [loadImagesForPage] but keeps the images pinned until the caller
  /// releases the returned lease. Callers that render asynchronously (PNG/PDF
  /// export) should prefer this API and release in `finally`.
  Future<AssetImageLease> loadImagesLeaseForPage(PageModel page) =>
      assetCache.loadManyLease(_assetIdsFor(page));

  Future<Uint8List?> thumbnailFor(PageSummary summary) {
    return _thumbnails.load(summary.id, () async {
      final model = _pageModelFor(summary);
      final lease = await assetCache.loadManyLease(_assetIdsFor(model));
      try {
        if (_disposed) return null;
        final longest = model.width > model.height ? model.width : model.height;
        final ratio = (220 / (longest <= 0 ? 1 : longest)).clamp(0.02, 0.6).toDouble();
        return await renderPagedPagePng(
          document: _meta,
          page: model,
          images: lease.images,
          pixelRatio: ratio,
          maxDimension: 320,
          maxPixels: 200000,
        );
      } finally {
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
      _saveStatus = SaveStatus.saving;
      _notify();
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
        _saveStatus = SaveStatus.saved;
        _notify();
      }
      return true;
    }
    final snapshot = _pending;
    // Replace the accumulator before calling into the repository so the
    // snapshot is not mutated by edits arriving while/after saving.
    _pending = SaveBatch();
    _saveStatus = SaveStatus.saving;
    _saveError = null;
    _notify();
    try {
      final updatedAt = repository.saveDocument(documentId, snapshot);
      _meta = _meta.copyWith(updatedAt: updatedAt);
      _saveStatus = SaveStatus.saved;
      _maxSaveTimer?.cancel();
      _maxSaveTimer = null;
      onDocumentChanged?.call(_meta);
      _notify();
      return true;
    } catch (error) {
      _pending.absorb(snapshot);
      _saveStatus = SaveStatus.failed;
      _saveError = error.toString();
      _maxSaveTimer?.cancel();
      _maxSaveTimer = null;
      _notify();
      _notice('save_failed');
      return false;
    }
  }

  /// Commits pending edits immediately. Returns false when saving failed and
  /// the caller should not navigate away or close the document.
  Future<bool> flush() async {
    if (_disposed) return false;
    _commitLiveGestures();
    _saveTimer?.cancel();
    _saveTimer = null;
    return _saveNow();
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
  }

  void _resetEraseState() {
    _eraseBeforePage = null;
    _eraseChanged = false;
    _eraseNotified = false;
  }

  void _pruneSelection() {
    final page = _page;
    if (page == null) {
      _selectedIds.clear();
      return;
    }
    final visibleIds = <String>{};
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) continue;
      for (final element in layer.elements) {
        visibleIds.add(element.id);
      }
    }
    _selectedIds.removeWhere((id) => !visibleIds.contains(id));
  }

  void _updateSummaryForPage(PageModel page) {
    final index = _pages.indexWhere((summary) => summary.id == page.id);
    if (index < 0) return;
    final old = _pages[index];
    _pages[index] = old.copyWith(hasBody: page.body != null);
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
    _updateSummaryForPage(normalizedAfter);
    _pruneSelection();
    _pending.absorb(batch);
    _thumbnails.clear();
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
    _updateSummaryForPage(after);
    _pruneSelection();
    _thumbnails.clear();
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
      _pruneSelection();
      _resetTransformState();
      _schedulePageResources(target);
    }
    _thumbnails.clear();
    _scheduleSave();
  }

  // ---------------------------------------------------------------------------
  // Tools and brush state
  // ---------------------------------------------------------------------------

  void setTool(EditorTool tool) {
    if (_disposed || _tool == tool) return;
    if (readOnly && tool != EditorTool.select && tool != EditorTool.hand) {
      _notice('workspace_read_only');
      return;
    }
    _commitLiveGestures();
    _tool = tool;
    if (tool != EditorTool.select) _selectedIds.clear();
    _resetTransformState();
    _notify();
  }

  void setActiveColor(ui.Color color) {
    if (_disposed) return;
    if (_tool == EditorTool.highlighter) {
      _highlighterColor = color;
    } else {
      _penColor = color;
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

  void addStroke(List<ui.Offset> points, List<double> pressures, bool highlighter) {
    if (!_requireWritable()) return;
    final layer = _editableLayer();
    final page = _page;
    if (layer == null || page == null || points.isEmpty) return;
    final element = StrokeElement(
      id: IdGenerator.next(),
      color: highlighter ? _highlighterColor : _penColor,
      width: highlighter ? _highlighterWidth : _penWidth,
      opacity: 1,
      highlighter: highlighter,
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
  }

  void eraseBegin() {
    if (_disposed || readOnly) return;
    if (_eraseBeforePage != null) eraseEnd();
    _eraseBeforePage = _page;
    _eraseChanged = false;
    _eraseNotified = false;
  }

  void eraseAt(ui.Offset point) {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null) return;
    if (_eraseBeforePage == null) {
      _eraseBeforePage = page;
      _eraseChanged = false;
    }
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
    final newLayers = <PageLayer>[];
    for (final layer in page.layers) {
      if (!candidates.any((candidate) => candidate.id == layer.id)) {
        newLayers.add(layer);
        continue;
      }
      final elements = List<CanvasElement>.from(layer.elements);
      for (var i = elements.length - 1; i >= 0; i--) {
        final element = elements[i];
        if (element is! StrokeElement) continue;
        final radius = element.width * 0.5 + 8;
        if (!strokeTouches(element, point, radius)) continue;
        changed = true;
        if (_eraserMode == EraserMode.stroke) {
          elements.removeAt(i);
        } else {
          final parts = splitStroke(element, point, radius);
          elements.removeAt(i);
          elements.insertAll(i, parts);
        }
      }
      newLayers.add(layer.copyWith(elements: elements));
    }
    if (!changed) return;
    _eraseChanged = true;
    _page = page.copyWith(layers: newLayers);
    _cachePage(_page!);
    _updateSummaryForPage(_page!);
    _pruneSelection();
    _notify();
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

  bool selectAt(ui.Offset point) {
    if (_disposed) return false;
    final page = _page;
    if (page == null) return false;
    for (final layer in page.layers.reversed) {
      if (!layer.visible || layer.locked) continue;
      for (final element in layer.elements.reversed) {
        if (element.visualBounds.inflate(4).contains(point)) {
          _selectedIds
            ..clear()
            ..add(element.id);
          _resetTransformState();
          _notify();
          return true;
        }
      }
    }
    if (_selectedIds.isNotEmpty) {
      _selectedIds.clear();
      _notify();
    }
    return false;
  }

  void selectByPolygon(List<ui.Offset> polygon, bool rectangle) {
    if (_disposed) return;
    final page = _page;
    if (page == null || polygon.length < 3) return;
    final bounds = boundsOfPoints(polygon);
    final selected = <String>{};
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) continue;
      for (final element in layer.elements) {
        final rect = element.visualBounds;
        final hit = rectangle
            ? rect.overlaps(bounds)
            : rectIntersectsPolygon(rect, polygon);
        if (hit) selected.add(element.id);
      }
    }
    _selectedIds
      ..clear()
      ..addAll(selected);
    _resetTransformState();
    _notify();
  }

  void beginSelectionTransform() {
    if (_disposed || readOnly) return;
    if (_transformBeforePage != null) endSelectionTransform();
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return;
    _transformBeforePage = page;
    _transformStartBounds = selectionBounds;
    final originals = <String, CanvasElement>{};
    for (final id in _selectedIds) {
      final element = page.elementById(id);
      if (element != null) originals[id] = element;
    }
    _transformOriginals = originals;
  }

  void updateSelectionTranslation(ui.Offset totalDelta) {
    if (_disposed || readOnly) return;
    final before = _transformBeforePage;
    final originals = _transformOriginals;
    if (before == null || originals.isEmpty) return;
    final newPage = _replaceElements(
      before,
      originals.map((id, element) => MapEntry(id, element.translated(totalDelta))),
    );
    _page = newPage;
    _cachePage(newPage);
    _notify();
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
      originals.map((id, element) => MapEntry(id, element.scaled(start, bounds))),
    );
    _page = newPage;
    _cachePage(newPage);
    _notify();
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
    final originals = <String, CanvasElement>{};
    for (final id in _selectedIds) {
      final element = page.elementById(id);
      if (element != null) originals[id] = element;
    }
    if (originals.isEmpty) return;
    final after = _replaceElements(
      page,
      originals.map((id, element) => MapEntry(id, element.translated(delta))),
    );
    _applyPageChange(after, label: 'transform');
  }

  PageModel _replaceElements(PageModel page, Map<String, CanvasElement> replacements) {
    return page.copyWith(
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
    final newElements = <CanvasElement>[];
    for (final item in _clipboard) {
      final moved = samePage ? item.translated(const ui.Offset(12, 12)) : item;
      final cloned = _cloneWithNewId(moved);
      newElements.add(cloned);
    }
    final newLayer = layer.copyWith(elements: [...layer.elements, ...newElements]);
    final after = page.copyWith(
      layers: [for (final l in page.layers) l.id == layer.id ? newLayer : l],
    );
    _selectedIds
      ..clear()
      ..addAll(newElements.map((e) => e.id));
    _applyPageChange(after, label: 'paste');
  }

  void deleteSelection() {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return;
    final after = page.copyWith(
      layers: [
        for (final layer in page.layers)
          if (layer.elements.any((element) => _selectedIds.contains(element.id)))
            layer.copyWith(
              elements: [
                for (final element in layer.elements)
                  if (!_selectedIds.contains(element.id)) element,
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
  }

  void editTextElement(String id, String markdown) {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null) return;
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
      color: page.body?.color ?? const ui.Color(0xFF222222),
      align: page.body?.align ?? TextAlignment.left,
      opacity: page.body?.opacity ?? 1,
    );
    _applyPageChange(
      page.copyWith(body: trimmed.isEmpty ? null : body),
      label: 'body',
    );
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
    int? rotation,
    bool? flipH,
    bool? flipV,
  }) {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null) return;
    final newLayers = [
      for (final layer in page.layers)
        if (layer.elements.any((e) => e.id == id))
          layer.copyWith(
            elements: [
              for (final e in layer.elements)
                if (e.id == id && e is ImageElement)
                  e.copyWith(
                    cropLeft: cropLeft,
                    cropTop: cropTop,
                    cropRight: cropRight,
                    cropBottom: cropBottom,
                    rotation: rotation,
                    flipH: flipH,
                    flipV: flipV,
                  )
                else
                  e,
            ],
          )
        else
          layer,
    ];
    _applyPageChange(page.copyWith(layers: newLayers), label: 'image');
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

  void _addElement(PageLayer layer, CanvasElement element, {required String label}) {
    final page = _page;
    if (page == null) return;
    final newLayer = layer.copyWith(elements: [...layer.elements, element]);
    final after = page.copyWith(
      layers: [for (final l in page.layers) l.id == layer.id ? newLayer : l],
    );
    _selectedIds
      ..clear()
      ..add(element.id);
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
    final safeName = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final dir = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}meowo-open'
      '${Platform.pathSeparator}$documentId',
    );
    await dir.create(recursive: true);
    final path = '${dir.path}${Platform.pathSeparator}$safeName';
    repository.extractAsset(documentId, assetId, path);
    await openFileWithSystem(path: path, mime: mime);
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
    if (page.layerById(id) == null) return;
    final remaining = [
      for (final layer in page.layers)
        if (layer.id != id) layer,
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
    _pages
      ..clear()
      ..addAll(afterPages);
    final normalizedAfterPage = _normalizedIndex(afterPage, afterIndex);
    _cachePage(normalizedAfterPage);
    _page = normalizedAfterPage;
    _pageIndex = afterIndex;
    _activeLayerId = afterActiveLayer;
    _selectedIds.clear();
    _resetTransformState();
    _resetEraseState();
    _pending.absorb(forwardBatch);
    _thumbnails.clear();
    _schedulePageResources(afterPage);
    _scheduleSave();
    _pushHistory(
      _HistoryEntry(
        label: label,
        weight: weight,
        undo: () {
          _pages
            ..clear()
            ..addAll(beforePages);
          _pending.absorb(backwardBatch);
          if (_page?.id == afterPage.id ||
              _page == null ||
              !_pages.any((p) => p.id == _page!.id)) {
            final normalized = _normalizedIndex(beforePage, beforeIndex);
            _cachePage(normalized);
            _page = normalized;
            _pageIndex = beforeIndex;
            _activeLayerId = beforeActiveLayer;
            _selectedIds.clear();
            _resetTransformState();
            _schedulePageResources(beforePage);
          } else {
            final id = _page!.id;
            final idx = _pages.indexWhere((p) => p.id == id);
            if (idx >= 0) _pageIndex = idx;
          }
          _thumbnails.clear();
          _scheduleSave();
        },
        redo: () {
          _pages
            ..clear()
            ..addAll(afterPages);
          _pending.absorb(forwardBatch);
          if (_page?.id == beforePage.id ||
              _page == null ||
              !_pages.any((p) => p.id == _page!.id)) {
            final normalized = _normalizedIndex(afterPage, afterIndex);
            _cachePage(normalized);
            _page = normalized;
            _pageIndex = afterIndex;
            _activeLayerId = afterActiveLayer;
            _selectedIds.clear();
            _resetTransformState();
            _schedulePageResources(afterPage);
          } else {
            final id = _page!.id;
            final idx = _pages.indexWhere((p) => p.id == id);
            if (idx >= 0) _pageIndex = idx;
          }
          _thumbnails.clear();
          _scheduleSave();
        },
      ),
    );
    _notify();
  }

  static List<PageSummary> _reindex(List<PageSummary> pages) => [
    for (var i = 0; i < pages.length; i++) pages[i].copyWith(index: i),
  ];

  bool addPageAfterCurrent() {
    if (!_requireWritable()) return false;
    final page = _page;
    if (page == null || _meta.isInfinite) return false;
    if (!_meta.isBook && _pages.length >= 500) {
      _notice('page_limit');
      return false;
    }
    final beforePages = List<PageSummary>.from(_pages);
    final beforeIndex = _pageIndex;
    final beforePage = page;
    final beforeActive = _activeLayerId;
    final insertIndex = _pageIndex + 1;
    final layerId = IdGenerator.next();
    final newPage = PageModel(
      id: IdGenerator.next(),
      index: insertIndex,
      width: page.width,
      height: page.height,
      background: _meta.isBook ? PageBackground.blank : _meta.paper.background,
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
    final afterList = List<PageSummary>.from(_pages)..insert(insertIndex, newPage.summary);
    final afterPages = _reindex(afterList);
    final forward = pageStructureBatch(order: afterPages, upsertPages: [newPage]);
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
      afterActiveLayer: layerId,
      forwardBatch: forward,
      backwardBatch: backward,
      label: 'page',
      weight: 4096,
    );
    return true;
  }

  bool duplicateCurrentPage() {
    if (!_requireWritable()) return false;
    final page = _page;
    if (page == null || _meta.isInfinite) return false;
    if (_meta.isBook && !page.isNotePage) {
      _notice('book_source_immutable');
      return false;
    }
    if (!_meta.isBook && _pages.length >= 500) {
      _notice('page_limit');
      return false;
    }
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
    final afterList = List<PageSummary>.from(_pages)..insert(insertIndex, newPage.summary);
    final afterPages = _reindex(afterList);
    final forward = pageStructureBatch(order: afterPages, upsertPages: [newPage]);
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
      afterActiveLayer: newPage.layers.isEmpty ? null : newPage.layers.first.id,
      forwardBatch: forward,
      backwardBatch: backward,
      label: 'page',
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
    final page = _page;
    if (page == null || _meta.isInfinite) return false;
    if (_pages.length <= 1) {
      _notice('page_minimum');
      return false;
    }
    if (_meta.isBook && !page.isNotePage) {
      _notice('book_source_immutable');
      return false;
    }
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
    _disposed = true;
    _saveTimer?.cancel();
    _saveTimer = null;
    _maxSaveTimer?.cancel();
    _maxSaveTimer = null;
    assetCache.removeListener(_onAssetCacheChanged);
    assetCache.dispose();
    _vectors.dispose();
    _thumbnails.clear();
    notice.dispose();
    super.dispose();
  }
}


