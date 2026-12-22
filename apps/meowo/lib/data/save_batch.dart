import '../core/models.dart';

class LayerWrite {
  const LayerWrite({required this.pageId, required this.layer});
  final String pageId;
  final PageLayer layer;
}

class ElementWrite {
  const ElementWrite({required this.layerId, required this.index, required this.element});
  final String layerId;
  final int index;
  final CanvasElement element;
}

/// Incremental persistence payload for one document.
///
/// Entities are keyed by id so multiple edits before a save collapse into one
/// small request instead of rewriting the whole document JSON.
class SaveBatch {
  String? title;
  BrushSettings? brushes;
  final Map<String, PageModel> upsertPages = {};
  final Set<String> deletePages = {};
  List<String>? pageOrder;
  final Map<String, LayerWrite> upsertLayers = {};
  final Set<String> deleteLayers = {};
  final Map<String, List<String>> layerOrder = {};
  final Map<String, ElementWrite> upsertElements = {};
  final Set<String> deleteElements = {};
  final Map<String, List<String>> elementOrder = {};
  final Map<String, Set<String>> _deletedPageLayers = {};

  bool get isEmpty =>
      title == null &&
      brushes == null &&
      upsertPages.isEmpty &&
      deletePages.isEmpty &&
      pageOrder == null &&
      upsertLayers.isEmpty &&
      deleteLayers.isEmpty &&
      layerOrder.isEmpty &&
      upsertElements.isEmpty &&
      deleteElements.isEmpty &&
      elementOrder.isEmpty;

  bool get isNotEmpty => !isEmpty;

  void clear() {
    title = null;
    brushes = null;
    upsertPages.clear();
    deletePages.clear();
    pageOrder = null;
    upsertLayers.clear();
    deleteLayers.clear();
    layerOrder.clear();
    upsertElements.clear();
    deleteElements.clear();
    elementOrder.clear();
    _deletedPageLayers.clear();
  }

  void upsertPage(PageModel page) {
    deletePages.remove(page.id);
    _deletedPageLayers.remove(page.id);
    upsertPages[page.id] = page;
  }

  /// Deletes [id] and all pending state for its layers.
  ///
  /// [layerIds] must include layers already persisted in the document (they
  /// are not present in [upsertLayers]); otherwise pending element upserts or
  /// element orders would survive the cascade delete and make the save fail.
  void deletePage(String id, {Iterable<String> layerIds = const []}) {
    upsertPages.remove(id);
    deletePages.add(id);
    if (pageOrder != null) {
      pageOrder = [
        for (final pageId in pageOrder!)
          if (pageId != id) pageId,
      ];
    }
    layerOrder.remove(id);
    final pageLayerIds = <String>{
      for (final entry in upsertLayers.entries)
        if (entry.value.pageId == id) entry.key,
      ...layerIds,
      ...?_deletedPageLayers[id],
    };
    _deletedPageLayers[id] = pageLayerIds;
    for (final layerId in pageLayerIds) {
      removeLayerInternal(layerId);
    }
    deleteLayers.removeAll(pageLayerIds);
  }

  void upsertLayer(String pageId, PageLayer layer) {
    deleteLayers.remove(layer.id);
    upsertLayers[layer.id] = LayerWrite(pageId: pageId, layer: layer);
  }

  void removeLayerInternal(String layerId) {
    upsertLayers.remove(layerId);
    elementOrder.remove(layerId);
    final elementIds = <String>{
      for (final entry in upsertElements.entries)
        if (entry.value.layerId == layerId) entry.key,
    };
    for (final elementId in elementIds) {
      upsertElements.remove(elementId);
    }
    for (final entry in layerOrder.entries) {
      if (!entry.value.contains(layerId)) continue;
      layerOrder[entry.key] = [
        for (final id in entry.value)
          if (id != layerId) id,
      ];
    }
  }

  void deleteLayer(String id) {
    removeLayerInternal(id);
    deleteLayers.add(id);
  }

  void upsertElement(String layerId, int index, CanvasElement element) {
    deleteElements.remove(element.id);
    upsertElements[element.id] = ElementWrite(
      layerId: layerId,
      index: index,
      element: element,
    );
  }

  void deleteElement(String id) {
    upsertElements.remove(id);
    deleteElements.add(id);
    for (final entry in elementOrder.entries) {
      if (!entry.value.contains(id)) continue;
      elementOrder[entry.key] = [
        for (final elementId in entry.value)
          if (elementId != id) elementId,
      ];
    }
  }

  void setPageOrder(List<String> ids) {
    pageOrder = List.unmodifiable(ids);
  }

  void setLayerOrder(String pageId, List<String> ids) {
    layerOrder[pageId] = List.unmodifiable(ids);
  }

  void setElementOrder(String layerId, List<String> ids) {
    elementOrder[layerId] = List.unmodifiable(ids);
  }

  void absorb(SaveBatch other) {
    if (other.title != null) title = other.title;
    if (other.brushes != null) brushes = other.brushes;
    for (final id in other.deletePages) {
      deletePage(
        id,
        layerIds: other._deletedPageLayers[id] ?? const <String>[],
      );
    }
    for (final id in other.deleteLayers) {
      deleteLayer(id);
    }
    for (final id in other.deleteElements) {
      deleteElement(id);
    }
    for (final entry in other.upsertPages.entries) {
      upsertPage(entry.value);
    }
    for (final entry in other.upsertLayers.entries) {
      deleteLayers.remove(entry.key);
      upsertLayers[entry.key] = entry.value;
    }
    final pendingAppendsByLayer = <String, List<ElementWrite>>{};
    for (final entry in other.upsertElements.entries) {
      deleteElements.remove(entry.key);
      upsertElements[entry.key] = entry.value;
      final layerId = entry.value.layerId;
      if (elementOrder.containsKey(layerId) &&
          !other.elementOrder.containsKey(layerId)) {
        (pendingAppendsByLayer[layerId] ??= <ElementWrite>[]).add(entry.value);
      }
    }
    if (other.pageOrder != null) pageOrder = List.unmodifiable(other.pageOrder!);
    for (final entry in other.layerOrder.entries) {
      layerOrder[entry.key] = List.unmodifiable(entry.value);
    }
    for (final entry in other.elementOrder.entries) {
      elementOrder[entry.key] = List.unmodifiable(entry.value);
    }
    for (final entry in pendingAppendsByLayer.entries) {
      final layerId = entry.key;
      final existing = elementOrder[layerId];
      if (existing == null) continue;
      final writes = entry.value..sort((a, b) => a.index.compareTo(b.index));
      final updated = List<String>.of(existing);
      var changed = false;
      for (final w in writes) {
        if (!updated.contains(w.element.id)) {
          final pos = w.index.clamp(0, updated.length);
          updated.insert(pos, w.element.id);
          changed = true;
        }
      }
      if (changed) {
        elementOrder[layerId] = List.unmodifiable(updated);
      }
    }
  }

  Map<String, dynamic> toRequest(String documentId) => {
    'documentId': documentId,
    if (title != null) 'title': title,
    if (brushes != null) 'brushes': brushes!.toJson(),
    if (upsertPages.isNotEmpty)
      'upsertPages': [for (final page in upsertPages.values) page.toPageWriteJson()],
    if (deletePages.isNotEmpty) 'deletePages': deletePages.toList(),
    if (pageOrder != null) 'pageOrder': pageOrder,
    if (upsertLayers.isNotEmpty)
      'upsertLayers': [
        for (final entry in upsertLayers.entries)
          {
            'id': entry.value.layer.id,
            'pageId': entry.value.pageId,
            'index': entry.value.layer.index,
            'name': entry.value.layer.name,
            'visible': entry.value.layer.visible,
            'locked': entry.value.layer.locked,
            'opacity': entry.value.layer.opacity,
          },
      ],
    if (deleteLayers.isNotEmpty) 'deleteLayers': deleteLayers.toList(),
    if (layerOrder.isNotEmpty)
      'layerOrder': [
        for (final entry in layerOrder.entries) {'pageId': entry.key, 'ids': entry.value},
      ],
    if (upsertElements.isNotEmpty)
      'upsertElements': [
        for (final entry in upsertElements.entries)
          {
            'id': entry.key,
            'layerId': entry.value.layerId,
            'index': entry.value.index,
            'data': entry.value.element.toJson(),
          },
      ],
    if (deleteElements.isNotEmpty) 'deleteElements': deleteElements.toList(),
    if (elementOrder.isNotEmpty)
      'elementOrder': [
        for (final entry in elementOrder.entries)
          {'layerId': entry.key, 'ids': entry.value},
      ],
  };
}

bool _sameFiniteDouble(double a, double b) =>
    a.isFinite && b.isFinite && a == b;

bool _sameNormalizedRotation(double a, double b) =>
    a.isFinite &&
    b.isFinite &&
    normalizeElementRotation(a) == normalizeElementRotation(b);

/// Direct field comparison for [CanvasElement]s avoiding expensive `jsonEncode`
/// allocations. Non-finite doubles conservatively return `false`.
bool _sameElement(CanvasElement a, CanvasElement b) {
  if (identical(a, b)) return true;
  if (a.runtimeType != b.runtimeType || a.id != b.id) return false;
  switch (a) {
    case StrokeElement():
      final o = b as StrokeElement;
      if (a.color != o.color ||
          !_sameFiniteDouble(a.width, o.width) ||
          !_sameFiniteDouble(a.opacity, o.opacity) ||
          a.highlighter != o.highlighter ||
          a.brush != o.brush ||
          a.fromElementId != o.fromElementId ||
          a.toElementId != o.toElementId ||
          a.points.length != o.points.length) {
        return false;
      }
      final ap = a.points;
      final bp = o.points;
      for (var i = 0; i < ap.length; i++) {
        final pa = ap[i];
        final pb = bp[i];
        if (identical(pa, pb)) {
          if (!pa.offset.dx.isFinite ||
              !pa.offset.dy.isFinite ||
              !pa.pressure.isFinite) {
            return false;
          }
          continue;
        }
        if (!_sameFiniteDouble(pa.offset.dx, pb.offset.dx) ||
            !_sameFiniteDouble(pa.offset.dy, pb.offset.dy) ||
            !_sameFiniteDouble(pa.pressure, pb.pressure)) {
          return false;
        }
      }
      return true;
    case TextElement():
      final o = b as TextElement;
      return _sameFiniteDouble(a.x, o.x) &&
          _sameFiniteDouble(a.y, o.y) &&
          _sameFiniteDouble(a.w, o.w) &&
          _sameFiniteDouble(a.h, o.h) &&
          a.markdown == o.markdown &&
          _sameFiniteDouble(a.fontSize, o.fontSize) &&
          _sameFiniteDouble(a.lineHeight, o.lineHeight) &&
          a.color == o.color &&
          a.align == o.align &&
          _sameNormalizedRotation(a.rotation, o.rotation) &&
          _sameFiniteDouble(a.opacity, o.opacity) &&
          a.cardTint == o.cardTint;
    case ImageElement():
      final o = b as ImageElement;
      return a.assetId == o.assetId &&
          _sameFiniteDouble(a.x, o.x) &&
          _sameFiniteDouble(a.y, o.y) &&
          _sameFiniteDouble(a.w, o.w) &&
          _sameFiniteDouble(a.h, o.h) &&
          _sameFiniteDouble(a.cropLeft, o.cropLeft) &&
          _sameFiniteDouble(a.cropTop, o.cropTop) &&
          _sameFiniteDouble(a.cropRight, o.cropRight) &&
          _sameFiniteDouble(a.cropBottom, o.cropBottom) &&
          _sameNormalizedRotation(a.rotation, o.rotation) &&
          a.flipH == o.flipH &&
          a.flipV == o.flipV &&
          _sameFiniteDouble(a.opacity, o.opacity);
    case AttachmentElement():
      final o = b as AttachmentElement;
      return a.assetId == o.assetId &&
          a.name == o.name &&
          a.mime == o.mime &&
          a.size == o.size &&
          _sameFiniteDouble(a.x, o.x) &&
          _sameFiniteDouble(a.y, o.y) &&
          _sameFiniteDouble(a.w, o.w) &&
          _sameFiniteDouble(a.h, o.h) &&
          _sameNormalizedRotation(a.rotation, o.rotation) &&
          _sameFiniteDouble(a.opacity, o.opacity);
  }
}

bool _sameBody(BodyText? a, BodyText? b) {
  if (identical(a, b)) return true;
  if (a == null || b == null) return false;
  return a.markdown == b.markdown &&
      a.fontSize == b.fontSize &&
      a.lineHeight == b.lineHeight &&
      a.color == b.color &&
      a.align == b.align &&
      a.opacity == b.opacity &&
      a.x == b.x &&
      a.y == b.y &&
      a.w == b.w &&
      a.h == b.h;
}

int _elementWeight(CanvasElement element) {
  if (element is StrokeElement) {
    return 64 + element.points.length * 48;
  }
  return 256 + (element is TextElement ? element.markdown.length * 2 : 0);
}

/// Computes the minimal persistence batch that turns [before] into [after].
/// Both pages are immutable; unchanged elements are shared by reference.
SaveBatch diffPage(PageModel before, PageModel after) {
  final batch = SaveBatch();
  if (identical(before, after)) return batch;
  final pageHeaderSame =
      before.id == after.id &&
      before.index == after.index &&
      before.width == after.width &&
      before.height == after.height &&
      before.background == after.background &&
      before.isNotePage == after.isNotePage &&
      before.sourceIndex == after.sourceIndex &&
      before.sourceAssetId == after.sourceAssetId &&
      before.margins == after.margins &&
      before.title == after.title;
  final bodySame = _sameBody(before.body, after.body);
  if (!pageHeaderSame || !bodySame) batch.upsertPage(after);

  // Fast path for the 99% ink-writing case: a single newly appended element
  // at the tail of one layer with all other layers and prefix elements shared
  // by identity (zero map/set/order allocations, unlocks native O(log N) append).
  if (before.layers.length == after.layers.length) {
    int? changedIdx;
    var singleLayerCandidate = true;
    for (var i = 0; i < before.layers.length; i++) {
      if (identical(before.layers[i], after.layers[i])) continue;
      if (changedIdx != null) {
        singleLayerCandidate = false;
        break;
      }
      changedIdx = i;
    }
    if (singleLayerCandidate && changedIdx != null) {
      final oldLayer = before.layers[changedIdx];
      final newLayer = after.layers[changedIdx];
      final layerMetaSame =
          oldLayer.id == newLayer.id &&
          oldLayer.index == newLayer.index &&
          oldLayer.name == newLayer.name &&
          oldLayer.visible == newLayer.visible &&
          oldLayer.locked == newLayer.locked &&
          oldLayer.opacity == newLayer.opacity;
      if (layerMetaSame &&
          newLayer.elements.length == oldLayer.elements.length + 1) {
        final added = newLayer.elements.last;
        var prefixIdentical = before.elementById(added.id) == null;
        if (prefixIdentical) {
          for (var i = 0; i < oldLayer.elements.length; i++) {
            if (!identical(oldLayer.elements[i], newLayer.elements[i])) {
              prefixIdentical = false;
              break;
            }
          }
        }
        if (prefixIdentical) {
          batch.upsertElement(newLayer.id, oldLayer.elements.length, added);
          return batch;
        }
      }
    }
  }

  final beforeLayerIds = [for (final layer in before.layers) layer.id];
  final afterLayerIds = [for (final layer in after.layers) layer.id];
  if (!_listEquals(beforeLayerIds, afterLayerIds)) {
    batch.setLayerOrder(before.id, afterLayerIds);
  }
  final beforeLayers = {for (final layer in before.layers) layer.id: layer};
  final afterLayers = {for (final layer in after.layers) layer.id: layer};

  for (final id in beforeLayers.keys) {
    if (!afterLayers.containsKey(id)) batch.deleteLayer(id);
  }
  for (final layer in after.layers) {
    final old = beforeLayers[layer.id];
    final layerChanged =
        old == null ||
        old.index != layer.index ||
        old.name != layer.name ||
        old.visible != layer.visible ||
        old.locked != layer.locked ||
        old.opacity != layer.opacity;
    if (layerChanged) batch.upsertLayer(after.id, layer);
  }

  final beforeElementIds = <String, List<String>>{};
  final beforeElements = <String, ({String layerId, int index, CanvasElement element})>{};
  for (final layer in before.layers) {
    beforeElementIds[layer.id] = [for (final element in layer.elements) element.id];
    for (var i = 0; i < layer.elements.length; i++) {
      final element = layer.elements[i];
      beforeElements[element.id] = (layerId: layer.id, index: i, element: element);
    }
  }
  final afterElementIds = <String, List<String>>{};
  final afterElements = <String, ({String layerId, int index, CanvasElement element})>{};
  for (final layer in after.layers) {
    afterElementIds[layer.id] = [for (final element in layer.elements) element.id];
    for (var i = 0; i < layer.elements.length; i++) {
      final element = layer.elements[i];
      afterElements[element.id] = (layerId: layer.id, index: i, element: element);
    }
  }

  for (final layer in after.layers) {
    final oldOrder = beforeElementIds[layer.id];
    final newOrder = afterElementIds[layer.id]!;
    if (oldOrder == null || !_listEquals(oldOrder, newOrder)) {
      if (oldOrder != null) batch.setElementOrder(layer.id, newOrder);
    }
  }

  for (final entry in beforeElements.entries) {
    final id = entry.key;
    if (!afterElements.containsKey(id)) {
      if (afterLayers.containsKey(entry.value.layerId)) {
        batch.deleteElement(id);
      }
    }
  }
  for (final entry in afterElements.entries) {
    final id = entry.key;
    final afterRecord = entry.value;
    final beforeRecord = beforeElements[id];
    final bool changed;
    if (beforeRecord == null || beforeRecord.layerId != afterRecord.layerId) {
      changed = true;
    } else if (identical(beforeRecord.element, afterRecord.element)) {
      // Pure elementIndex shift within the same layer is handled by
      // elementOrder without re-serializing or re-upserting untouched elements.
      changed = false;
    } else {
      changed = !_sameElement(beforeRecord.element, afterRecord.element);
    }
    if (changed) {
      batch.upsertElement(afterRecord.layerId, afterRecord.index, afterRecord.element);
    }
  }
  return batch;
}

int estimateDiffWeight(PageModel before, PageModel after) {
  if (identical(before, after)) return 0;
  var total = 0;
  final beforeById = <String, CanvasElement>{
    for (final (_, element) in before.allElements) element.id: element,
  };
  final afterById = <String, CanvasElement>{
    for (final (_, element) in after.allElements) element.id: element,
  };
  for (final entry in afterById.entries) {
    final old = beforeById[entry.key];
    if (old == null) {
      total += _elementWeight(entry.value);
    } else if (!identical(old, entry.value) &&
        !_sameElement(old, entry.value)) {
      total += _elementWeight(old) + _elementWeight(entry.value);
    }
  }
  for (final entry in beforeById.entries) {
    if (!afterById.containsKey(entry.key)) {
      total += _elementWeight(entry.value);
    }
  }
  if (!_sameBody(before.body, after.body)) {
    final beforeText = before.body?.markdown.length ?? 0;
    final afterText = after.body?.markdown.length ?? 0;
    total += 512 + (beforeText + afterText) * 2;
  }
  if (before.title != after.title) {
    total += 128 + (before.title.length + after.title.length) * 2;
  }
  final beforeLayers = {for (final layer in before.layers) layer.id: layer};
  final afterLayers = {for (final layer in after.layers) layer.id: layer};
  for (final entry in afterLayers.entries) {
    final old = beforeLayers[entry.key];
    if (old == null) {
      total += 512;
    } else if (!identical(old, entry.value) &&
        (old.index != entry.value.index ||
            old.name != entry.value.name ||
            old.visible != entry.value.visible ||
            old.locked != entry.value.locked ||
            old.opacity != entry.value.opacity)) {
      total += 128 + (old.name.length + entry.value.name.length) * 2;
    }
  }
  for (final id in beforeLayers.keys) {
    if (!afterLayers.containsKey(id)) total += 512;
  }
  return total;
}

bool _listEquals(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Structural document batch helpers used when pages are added/deleted.
SaveBatch pageStructureBatch({
  required List<PageSummary> order,
  Iterable<PageModel> upsertPages = const [],
  Iterable<String> deletePages = const [],
  Map<String, Iterable<String>> deletePageLayers = const {},
}) {
  final batch = SaveBatch();
  for (final id in deletePages) {
    batch.deletePage(id, layerIds: deletePageLayers[id] ?? const []);
  }
  for (final page in upsertPages) {
    batch.upsertPage(page);
    for (final layer in page.layers) {
      batch.upsertLayer(page.id, layer);
      for (var i = 0; i < layer.elements.length; i++) {
        batch.upsertElement(layer.id, i, layer.elements[i]);
      }
    }
  }
  batch.pageOrder = [for (final page in order) page.id];
  return batch;
}
