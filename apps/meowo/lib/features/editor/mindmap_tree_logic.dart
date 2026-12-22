import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui';

import '../../core/models.dart';
import 'study_board_logic.dart';

bool _isConnectableCard(CanvasElement el) =>
    el is TextElement || el is ImageElement || el is AttachmentElement;

bool _isFiniteRect(Rect r) =>
    r.left.isFinite &&
    r.top.isFinite &&
    r.right.isFinite &&
    r.bottom.isFinite &&
    r.width >= 0 &&
    r.height >= 0;

/// Directed connector graph extracted from all visible layers of a [PageModel].
///
/// Used for non-destructive Mindmap subtree folding (`-` / `+N`), branch
/// selection, `Tab`/`Enter` child & sibling authoring, and 1-tap horizontal
/// tree re-layout.
class MindmapGraph {
  MindmapGraph._({
    required this.cardsById,
    required this.connectors,
    required this.childrenById,
    required this.parentsById,
  });

  factory MindmapGraph.fromPage(PageModel page) {
    final cardsById = <String, CanvasElement>{};
    final connectors = <StrokeElement>[];
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      for (final el in layer.elements) {
        if (_isConnectableCard(el)) {
          cardsById[el.id] = el;
        } else if (el is StrokeElement && el.isConnector) {
          connectors.add(el);
        }
      }
    }

    final childrenById = <String, List<String>>{};
    final parentsById = <String, List<String>>{};
    final seenEdges = <String>{};
    for (final conn in connectors) {
      final from = conn.fromElementId!;
      final to = conn.toElementId!;
      if (from == to ||
          !cardsById.containsKey(from) ||
          !cardsById.containsKey(to)) {
        continue;
      }
      if (!seenEdges.add('$from->$to')) continue;
      childrenById.putIfAbsent(from, () => <String>[]).add(to);
      parentsById.putIfAbsent(to, () => <String>[]).add(from);
    }

    // Sort children deterministically top-to-bottom, left-to-right.
    int compareByPos(String aId, String bId) {
      final a = connectorElementBounds(cardsById[aId]!);
      final b = connectorElementBounds(cardsById[bId]!);
      final yCmp = a.top.compareTo(b.top);
      if (yCmp != 0) return yCmp;
      final xCmp = a.left.compareTo(b.left);
      return xCmp != 0 ? xCmp : aId.compareTo(bId);
    }

    for (final list in childrenById.values) {
      if (list.length > 1) list.sort(compareByPos);
    }
    for (final list in parentsById.values) {
      if (list.length > 1) list.sort(compareByPos);
    }

    return MindmapGraph._(
      cardsById: cardsById,
      connectors: connectors,
      childrenById: childrenById,
      parentsById: parentsById,
    );
  }

  final Map<String, CanvasElement> cardsById;
  final List<StrokeElement> connectors;
  final Map<String, List<String>> childrenById;
  final Map<String, List<String>> parentsById;

  bool get hasConnectors => childrenById.isNotEmpty;

  /// Primary parent of [cardId], or `null` if [cardId] is a root/isolated card.
  String? primaryParentOf(String cardId) {
    final parents = parentsById[cardId];
    return (parents != null && parents.isNotEmpty) ? parents.first : null;
  }

  /// Cycle-safe BFS returning all reachable descendant card IDs of [rootId]
  /// (strictly excluding [rootId] itself).
  Set<String> descendantsOf(String rootId) {
    final visited = <String>{};
    final queue = Queue<String>();
    for (final child in childrenById[rootId] ?? const <String>[]) {
      if (child != rootId && visited.add(child)) {
        queue.add(child);
      }
    }
    while (queue.isNotEmpty) {
      final cur = queue.removeFirst();
      for (final next in childrenById[cur] ?? const <String>[]) {
        if (next != rootId && visited.add(next)) {
          queue.add(next);
        }
      }
    }
    return visited;
  }

  /// Computes the set of card IDs AND connector IDs hidden when [foldedRoots]
  /// are collapsed. Folded roots themselves remain visible (with a `+N` badge).
  ///
  /// Handles DAG diamonds safely: a descendant card is hidden if all of its
  /// incoming paths originate from folded roots — or for standard tree edges,
  /// simply all descendants of every folded root that is not itself a root
  /// with an independent unfolded parent outside the folded set.
  Set<String> computeHiddenElementIds(Set<String> foldedRoots) {
    if (foldedRoots.isEmpty || childrenById.isEmpty) return const {};
    final validFolded = <String>{
      for (final id in foldedRoots)
        if (childrenById.containsKey(id)) id,
    };
    if (validFolded.isEmpty) return const {};

    // Start from every card that is NOT a pure descendant of a folded root:
    // specifically, mark all descendants of folded roots as candidates, then
    // keep any card reachable from an unfolded root without passing through
    // a folded root!
    final candidateHidden = <String>{};
    for (final root in validFolded) {
      candidateHidden.addAll(descendantsOf(root));
    }
    // Never hide an active folded root unless an ancestor of it is ALSO folded.
    final rootsNotHiddenByAncestor = <String>{
      for (final id in cardsById.keys)
        if (!candidateHidden.contains(id)) id,
    };

    // Guard against pure cycles where every node is a descendant of another
    // folded root: keep at least one folded root per unreachable cycle visible!
    final visibleCards = <String>{...rootsNotHiddenByAncestor};
    void expandFrom(Iterable<String> seeds) {
      final queue = Queue<String>.of(seeds);
      while (queue.isNotEmpty) {
        final cur = queue.removeFirst();
        if (validFolded.contains(cur)) continue; // Stop below folded node!
        for (final child in childrenById[cur] ?? const <String>[]) {
          if (visibleCards.add(child)) {
            queue.add(child);
          }
        }
      }
    }

    expandFrom(rootsNotHiddenByAncestor);
    for (final root in validFolded) {
      if (!visibleCards.contains(root)) {
        // Check if root is reachable from any ALREADY visible folded root;
        // if not, it belongs to a pure cycle whose nodes all got marked hidden!
        var coveredByVisibleFolded = false;
        for (final other in validFolded) {
          if (other != root &&
              visibleCards.contains(other) &&
              descendantsOf(other).contains(root)) {
            coveredByVisibleFolded = true;
            break;
          }
        }
        if (!coveredByVisibleFolded) {
          visibleCards.add(root);
        }
      }
    }

    final hiddenCards = <String>{
      for (final id in candidateHidden)
        if (!visibleCards.contains(id)) id,
    };
    if (hiddenCards.isEmpty) return const {};

    final hiddenAll = <String>{...hiddenCards};
    for (final conn in connectors) {
      final from = conn.fromElementId!;
      final to = conn.toElementId!;
      if (hiddenCards.contains(from) ||
          hiddenCards.contains(to) ||
          validFolded.contains(from)) {
        hiddenAll.add(conn.id);
      }
    }
    return hiddenAll;
  }

  /// Maps each currently visible card that has >= 1 child to its total
  /// descendant card count (used to render `-` / `+N` fold pills).
  Map<String, int> visibleFoldableParents(Set<String> foldedRoots) {
    if (childrenById.isEmpty) return const {};
    final hidden = computeHiddenElementIds(foldedRoots);
    final result = <String, int>{};
    for (final parentId in childrenById.keys) {
      if (hidden.contains(parentId)) continue;
      final descCount = descendantsOf(parentId).length;
      if (descCount > 0) {
        result[parentId] = descCount;
      }
    }
    return result;
  }
}

/// Computes a collision-free world-space origin for a new child card to the
/// right of [parent] (for `Tab` / `+ Child` authoring).
Offset computeNextChildCardOrigin(
  PageModel page,
  CanvasElement parent, {
  required double cardWidth,
  required double cardHeight,
  Set<String> hiddenIds = const {},
  double horizontalGap = 76.0,
  double verticalGap = 22.0,
}) {
  final parentBounds = connectorElementBounds(parent);
  final graph = MindmapGraph.fromPage(page);
  final existingChildren = graph.childrenById[parent.id] ?? const <String>[];
  final occupied = <Rect>[];
  for (final layer in page.layers) {
    if (!layer.visible) continue;
    for (final el in layer.elements) {
      if (hiddenIds.contains(el.id) || !_isConnectableCard(el)) continue;
      final b = connectorElementBounds(el);
      if (_isFiniteRect(b)) occupied.add(b);
    }
  }

  final targetX = parentBounds.right + horizontalGap;
  double desiredY = parentBounds.top;
  if (existingChildren.isNotEmpty) {
    double maxChildBottom = -double.infinity;
    for (final cid in existingChildren) {
      if (hiddenIds.contains(cid)) continue;
      final childEl = graph.cardsById[cid];
      if (childEl != null) {
        final cb = connectorElementBounds(childEl);
        if (_isFiniteRect(cb) && cb.bottom > maxChildBottom) {
          maxChildBottom = cb.bottom;
        }
      }
    }
    if (maxChildBottom.isFinite) {
      desiredY = maxChildBottom + verticalGap;
    }
  }
  return _findClearVerticalSlot(
    targetX,
    desiredY,
    cardWidth,
    cardHeight,
    occupied,
    verticalGap: verticalGap,
  );
}

/// Computes a collision-free world-space origin for a new sibling card directly
/// beneath [sibling] (for `Enter` / `+ Sibling` authoring).
Offset computeNextSiblingCardOrigin(
  PageModel page,
  CanvasElement sibling, {
  required double cardWidth,
  required double cardHeight,
  Set<String> hiddenIds = const {},
  double verticalGap = 22.0,
}) {
  final sibBounds = connectorElementBounds(sibling);
  final occupied = <Rect>[];
  for (final layer in page.layers) {
    if (!layer.visible) continue;
    for (final el in layer.elements) {
      if (hiddenIds.contains(el.id) || !_isConnectableCard(el)) continue;
      final b = connectorElementBounds(el);
      if (_isFiniteRect(b)) occupied.add(b);
    }
  }
  return _findClearVerticalSlot(
    sibBounds.left,
    sibBounds.bottom + verticalGap,
    cardWidth,
    cardHeight,
    occupied,
    verticalGap: verticalGap,
  );
}

Offset _findClearVerticalSlot(
  double x,
  double startY,
  double w,
  double h,
  List<Rect> occupied, {
  double verticalGap = 22.0,
}) {
  var y = startY;
  for (var attempt = 0; attempt < 200; attempt++) {
    final candidate = Rect.fromLTWH(x, y, w, h);
    Rect? hit;
    for (final other in occupied) {
      if (candidate.inflate(6.0).overlaps(other)) {
        hit = other;
        break;
      }
    }
    if (hit == null) return Offset(x, y);
    y = hit.bottom + verticalGap;
  }
  return Offset(x, y);
}

class _TreeLayoutNode {
  _TreeLayoutNode({required this.id, required this.bounds});

  final String id;
  final Rect bounds;
  final List<_TreeLayoutNode> children = <_TreeLayoutNode>[];
  double subtreeHeight = 0;
}

/// Output of [computeMindmapTreeRelayout]: per-card translation deltas and
/// freshly routed horizontal Bézier connector polylines.
class MindmapRelayoutResult {
  const MindmapRelayoutResult({
    required this.cardDeltas,
    required this.reroutedConnectors,
    required this.nodeCount,
  });

  final Map<String, Offset> cardDeltas;
  final Map<String, List<StrokePoint>> reroutedConnectors;
  final int nodeCount;

  bool get isEmpty => cardDeltas.isEmpty && reroutedConnectors.isEmpty;
}

/// Runs a zero-overlap, balanced left-to-right hierarchical tree layout across
/// all visible connected Mindmap trees on [page], keeping isolated drawings &
/// locked-layer cards untouched, carrying folded root subtrees along cleanly,
/// and re-routing all affected connectors horizontally!
MindmapRelayoutResult computeMindmapTreeRelayout(
  PageModel page, {
  Set<String> hiddenIds = const {},
  Set<String> foldedRoots = const {},
  bool editableOnly = true,
  double colGap = 76.0,
  double rowGap = 24.0,
  double treeGap = 64.0,
}) {
  final graph = MindmapGraph.fromPage(page);
  if (!graph.hasConnectors) {
    return const MindmapRelayoutResult(
      cardDeltas: {},
      reroutedConnectors: {},
      nodeCount: 0,
    );
  }

  final lockedElementIds = <String>{};
  for (final layer in page.layers) {
    if (!layer.visible || layer.locked) {
      for (final el in layer.elements) {
        lockedElementIds.add(el.id);
      }
    }
  }

  // Collect all visible connected cards (excluding locked cards when editableOnly
  // so locked cards stay anchored and arrows never detach from them!).
  final visibleConnected = <String>{};
  final visibleChildren = <String, List<String>>{};
  final visibleIndegree = <String, int>{};

  for (final entry in graph.childrenById.entries) {
    final from = entry.key;
    if (hiddenIds.contains(from)) continue;
    if (editableOnly && lockedElementIds.contains(from)) continue;
    for (final to in entry.value) {
      if (hiddenIds.contains(to)) continue;
      if (editableOnly && lockedElementIds.contains(to)) continue;
      visibleConnected
        ..add(from)
        ..add(to);
      visibleChildren.putIfAbsent(from, () => <String>[]).add(to);
      visibleIndegree[to] = (visibleIndegree[to] ?? 0) + 1;
      visibleIndegree.putIfAbsent(from, () => 0);
    }
  }
  if (visibleConnected.isEmpty) {
    return const MindmapRelayoutResult(
      cardDeltas: {},
      reroutedConnectors: {},
      nodeCount: 0,
    );
  }

  final boundsById = <String, Rect>{
    for (final id in visibleConnected)
      id: connectorElementBounds(graph.cardsById[id]!),
  };

  int readingOrder(String a, String b) {
    final ra = boundsById[a]!;
    final rb = boundsById[b]!;
    final yCmp = ra.top.compareTo(rb.top);
    if (yCmp != 0) return yCmp;
    final xCmp = ra.left.compareTo(rb.left);
    return xCmp != 0 ? xCmp : a.compareTo(b);
  }

  // Preserve the top-left anchor of the existing mindmap bounding box so
  // re-laying out feels anchored in place instead of teleporting far away.
  var anchorX = double.infinity;
  var anchorY = double.infinity;
  for (final r in boundsById.values) {
    if (_isFiniteRect(r)) {
      if (r.left < anchorX) anchorX = r.left;
      if (r.top < anchorY) anchorY = r.top;
    }
  }
  if (!anchorX.isFinite) anchorX = 56.0;
  if (!anchorY.isFinite) anchorY = 56.0;

  // Build spanning forest from indegree-0 roots (plus deterministic tie-breaks
  // for pure cycle components).
  final roots = [
    for (final id in visibleConnected)
      if ((visibleIndegree[id] ?? 0) == 0) id,
  ]..sort(readingOrder);

  final claimed = <String>{};
  final forest = <_TreeLayoutNode>[];

  _TreeLayoutNode buildSpanningTree(String id) {
    claimed.add(id);
    final node = _TreeLayoutNode(id: id, bounds: boundsById[id]!);
    final kids = List<String>.of(visibleChildren[id] ?? const <String>[])
      ..sort(readingOrder);
    for (final kid in kids) {
      if (!claimed.contains(kid)) {
        node.children.add(buildSpanningTree(kid));
      }
    }
    return node;
  }

  for (final r in roots) {
    if (!claimed.contains(r)) {
      forest.add(buildSpanningTree(r));
    }
  }
  final remaining = [
    for (final id in visibleConnected)
      if (!claimed.contains(id)) id,
  ]..sort(readingOrder);
  for (final id in remaining) {
    if (!claimed.contains(id)) {
      forest.add(buildSpanningTree(id));
    }
  }

  // Compute max column width per depth so sibling columns align crisply!
  final colWidthByDepth = <int, double>{};
  void measureWidths(_TreeLayoutNode node, int depth) {
    final cur = colWidthByDepth[depth] ?? 0.0;
    if (node.bounds.width > cur) {
      colWidthByDepth[depth] = node.bounds.width;
    }
    for (final child in node.children) {
      measureWidths(child, depth + 1);
    }
  }

  double measureHeights(_TreeLayoutNode node) {
    if (node.children.isEmpty) {
      node.subtreeHeight = node.bounds.height;
      return node.subtreeHeight;
    }
    var sum = 0.0;
    for (var i = 0; i < node.children.length; i++) {
      if (i > 0) sum += rowGap;
      sum += measureHeights(node.children[i]);
    }
    node.subtreeHeight = math.max(node.bounds.height, sum);
    return node.subtreeHeight;
  }

  for (final tree in forest) {
    measureWidths(tree, 0);
    measureHeights(tree);
  }

  final maxDepth = colWidthByDepth.keys.isEmpty
      ? 0
      : colWidthByDepth.keys.reduce(math.max);
  final colXByDepth = <int, double>{0: anchorX};
  for (var d = 1; d <= maxDepth; d++) {
    colXByDepth[d] =
        colXByDepth[d - 1]! + (colWidthByDepth[d - 1] ?? 240.0) + colGap;
  }

  final targetTopLeft = <String, Offset>{};
  void place(_TreeLayoutNode node, int depth, double topY) {
    final x = colXByDepth[depth] ?? anchorX;
    final y = topY + (node.subtreeHeight - node.bounds.height) * 0.5;
    targetTopLeft[node.id] = Offset(x, y);
    if (node.children.isEmpty) return;
    var childrenSum = 0.0;
    for (var i = 0; i < node.children.length; i++) {
      if (i > 0) childrenSum += rowGap;
      childrenSum += node.children[i].subtreeHeight;
    }
    var childY = topY + (node.subtreeHeight - childrenSum) * 0.5;
    for (final child in node.children) {
      place(child, depth + 1, childY);
      childY += child.subtreeHeight + rowGap;
    }
  }

  var curTreeY = anchorY;
  for (final tree in forest) {
    place(tree, 0, curTreeY);
    curTreeY += tree.subtreeHeight + treeGap;
  }

  final cardDeltas = <String, Offset>{};
  final placedBounds = <String, Rect>{
    for (final entry in graph.cardsById.entries)
      entry.key: connectorElementBounds(entry.value),
  };
  for (final id in visibleConnected) {
    final oldRect = boundsById[id]!;
    final tl = targetTopLeft[id] ?? oldRect.topLeft;
    final delta = Offset(tl.dx - oldRect.left, tl.dy - oldRect.top);
    if (delta.distanceSquared > 0.25) {
      cardDeltas[id] = delta;
      placedBounds[id] = oldRect.shift(delta);
    }
  }

  // Carry any hidden collapsed descendants along with their moved folded root!
  if (foldedRoots.isNotEmpty && hiddenIds.isNotEmpty) {
    for (final rootId in foldedRoots) {
      final delta = cardDeltas[rootId];
      if (delta == null) continue;
      for (final descId in graph.descendantsOf(rootId)) {
        if (!hiddenIds.contains(descId)) continue;
        if (editableOnly && lockedElementIds.contains(descId)) continue;
        if (cardDeltas.containsKey(descId)) continue;
        final descEl = graph.cardsById[descId];
        if (descEl != null) {
          cardDeltas[descId] = delta;
          placedBounds[descId] = connectorElementBounds(descEl).shift(delta);
        }
      }
    }
  }

  // Re-route every unlocked connector (including hidden connectors attached to
  // moved folded roots!) using each card's ACTUAL final bounds so arrows NEVER
  // detach from locked cards or folded descendants!
  final reroutedConnectors = <String, List<StrokePoint>>{};
  for (final conn in graph.connectors) {
    if (editableOnly && lockedElementIds.contains(conn.id)) continue;
    final fromId = conn.fromElementId!;
    final toId = conn.toElementId!;
    final touchesLayout =
        visibleConnected.contains(fromId) ||
        visibleConnected.contains(toId) ||
        cardDeltas.containsKey(fromId) ||
        cardDeltas.containsKey(toId);
    if (!touchesLayout) continue;
    final fromBounds = placedBounds[fromId];
    final toBounds = placedBounds[toId];
    if (fromBounds == null || toBounds == null) continue;
    reroutedConnectors[conn.id] = buildConnectorArrowPoints(
      fromBounds,
      toBounds,
      forceHorizontal: true,
    );
  }

  return MindmapRelayoutResult(
    cardDeltas: cardDeltas,
    reroutedConnectors: reroutedConnectors,
    nodeCount: visibleConnected.length,
  );
}
