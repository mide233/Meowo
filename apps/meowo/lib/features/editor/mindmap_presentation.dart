import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../../core/models.dart';
import 'mindmap_tree_logic.dart';
import 'study_board_logic.dart';

/// A single step along a topological Mindmap walkthrough / presentation tour.
class MindmapTourStep {
  const MindmapTourStep({
    required this.nodeId,
    required this.depth,
    required this.title,
    required this.breadcrumb,
    required this.childIds,
    required this.nodeBounds,
    required this.branchBounds,
  });

  final String nodeId;
  final int depth;
  final String title;
  final List<String> breadcrumb;
  final List<String> childIds;

  /// World bounds of the active node itself.
  final Rect nodeBounds;

  /// World bounds framing the active node AND its direct children.
  final Rect branchBounds;

  bool get hasChildren => childIds.isNotEmpty;
}

String _extractNodeTitle(CanvasElement el, {String fallback = 'Card'}) {
  if (el is TextElement) {
    for (final rawLine in el.markdown.split('\n')) {
      var line = rawLine.trim();
      if (line.isEmpty) continue;
      // Skip bare wiki-link citation lines like `[[Book#p12]]` when a quote follows.
      if (line.startsWith('[[') && line.endsWith(']]')) continue;
      line = line
          .replaceFirst(RegExp(r'^#{1,6}\s+'), '')
          .replaceFirst(RegExp(r'^>+\s*'), '')
          .replaceFirst(RegExp(r'^[-*+]\s+(?:\[[ xX]\]\s+)?'), '')
          .replaceAll(RegExp(r'\*\*|\*|__|`|~~'), '')
          .trim();
      if (line.isNotEmpty) {
        return line.length > 72 ? '${line.substring(0, 72)}…' : line;
      }
    }
    final raw = el.markdown.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (raw.isNotEmpty) {
      return raw.length > 72 ? '${raw.substring(0, 72)}…' : raw;
    }
  }
  return fallback;
}

/// Builds a cycle-safe, deterministic pre-order DFS presentation tour across
/// the Mindmap on [page] (starting from [startRootId] if provided, otherwise
/// across all topological roots in natural reading order).
List<MindmapTourStep> buildMindmapTour(
  PageModel page, {
  String? startRootId,
  Set<String> hiddenIds = const {},
}) {
  final graph = MindmapGraph.fromPage(page);
  if (!graph.hasConnectors) return const [];

  final visibleConnected = <String>{};
  for (final entry in graph.childrenById.entries) {
    if (hiddenIds.contains(entry.key)) continue;
    for (final child in entry.value) {
      if (hiddenIds.contains(child)) continue;
      visibleConnected
        ..add(entry.key)
        ..add(child);
    }
  }
  if (visibleConnected.isEmpty) return const [];

  int readingOrder(String a, String b) {
    final ra = connectorElementBounds(graph.cardsById[a]!);
    final rb = connectorElementBounds(graph.cardsById[b]!);
    final yCmp = ra.top.compareTo(rb.top);
    if (yCmp != 0) return yCmp;
    final xCmp = ra.left.compareTo(rb.left);
    return xCmp != 0 ? xCmp : a.compareTo(b);
  }

  final seeds = <String>[];
  final startHasVisibleChildren = startRootId != null &&
      !hiddenIds.contains(startRootId) &&
      (graph.childrenById[startRootId] ?? const <String>[])
          .any((c) => !hiddenIds.contains(c) && graph.cardsById.containsKey(c));
  if (startHasVisibleChildren) {
    seeds.add(startRootId);
  } else {
    final roots = [
      for (final id in visibleConnected)
        if ((graph.parentsById[id] ?? const <String>[])
            .where((p) => visibleConnected.contains(p))
            .isEmpty)
          id,
    ]..sort(readingOrder);
    seeds.addAll(roots);
    // Fallback for pure cycles with no indegree-0 root: pick the leftmost
    // node first (natural left-to-right Mindmap root!), breaking ties by top.
    if (seeds.isEmpty) {
      final allSorted = visibleConnected.toList()
        ..sort((a, b) {
          final ra = connectorElementBounds(graph.cardsById[a]!);
          final rb = connectorElementBounds(graph.cardsById[b]!);
          final xCmp = ra.left.compareTo(rb.left);
          if (xCmp != 0) return xCmp;
          final yCmp = ra.top.compareTo(rb.top);
          return yCmp != 0 ? yCmp : a.compareTo(b);
        });
      seeds.add(allSorted.first);
    }
  }

  final steps = <MindmapTourStep>[];
  final visited = <String>{};

  void dfs(String id, int depth, List<String> ancestors) {
    if (!visited.add(id)) return;
    final el = graph.cardsById[id];
    if (el == null) return;
    final nodeBounds = connectorElementBounds(el);
    final title = _extractNodeTitle(el);
    final breadcrumb = List<String>.unmodifiable([...ancestors, title]);
    final directChildren = <String>[
      for (final cid in graph.childrenById[id] ?? const <String>[])
        if (!hiddenIds.contains(cid) &&
            graph.cardsById.containsKey(cid) &&
            !visited.contains(cid))
          cid,
    ];
    var branchBounds = nodeBounds;
    for (final cid in directChildren) {
      final cb = connectorElementBounds(graph.cardsById[cid]!);
      if (cb.isFinite) branchBounds = branchBounds.expandToInclude(cb);
    }
    steps.add(
      MindmapTourStep(
        nodeId: id,
        depth: depth,
        title: title,
        breadcrumb: breadcrumb,
        childIds: List<String>.unmodifiable(directChildren),
        nodeBounds: nodeBounds,
        branchBounds: branchBounds,
      ),
    );
    for (final cid in directChildren) {
      dfs(cid, depth + 1, breadcrumb);
    }
  }

  for (final s in seeds) {
    dfs(s, 0, const []);
  }
  return List.unmodifiable(steps);
}

/// Non-destructive live state controller for Mindmap Active-Recall Presentation
/// Mode (Feynman Veil + Spotlight + step-by-step camera tour).
class MindmapPresentationController extends ChangeNotifier {
  MindmapPresentationController({
    required this.steps,
    bool recallVeilEnabled = true,
  }) : assert(steps.isNotEmpty, 'MindmapPresentationController requires >= 1 step') {
    _recallVeilEnabled = recallVeilEnabled;
  }

  /// Finds the index of [nodeId] inside [steps], or `null` if not present.
  static int? indexOfNode(List<MindmapTourStep> steps, String? nodeId) {
    if (nodeId == null) return null;
    for (var i = 0; i < steps.length; i++) {
      if (steps[i].nodeId == nodeId) return i;
    }
    return null;
  }

  final List<MindmapTourStep> steps;
  int _currentIndex = 0;
  late bool _recallVeilEnabled;
  final Set<String> _revealedChildIds = {};
  bool _disposed = false;

  int get currentIndex => _currentIndex;
  int get stepCount => steps.length;
  bool get recallVeilEnabled => _recallVeilEnabled;
  bool get canGoPrevious => _currentIndex > 0;
  bool get canGoNext => _currentIndex + 1 < steps.length;

  MindmapTourStep get currentStep => steps[_currentIndex];

  /// Direct children of [currentStep] currently hidden behind the active-recall
  /// Feynman veil.
  Set<String> get veiledChildIds {
    if (!_recallVeilEnabled || steps.isEmpty) return const {};
    final step = currentStep;
    if (!step.hasChildren) return const {};
    return {
      for (final cid in step.childIds)
        if (!_revealedChildIds.contains(cid)) cid,
    };
  }

  bool get hasUnrevealedChildren => veiledChildIds.isNotEmpty;

  /// World rect to frame cleanly in the camera for the current step.
  Rect get currentCameraTarget => currentStep.hasChildren
      ? currentStep.branchBounds
      : currentStep.nodeBounds;

  /// Element IDs highlighted inside the active spotlight.
  Set<String> get spotlightElementIds {
    if (steps.isEmpty) return const {};
    final step = currentStep;
    return {step.nodeId, ...step.childIds};
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  void toggleRecallVeil() {
    _recallVeilEnabled = !_recallVeilEnabled;
    if (!_recallVeilEnabled) {
      _revealedChildIds.clear();
    }
    _emit();
  }

  void revealChild(String childId) {
    if (_revealedChildIds.add(childId)) {
      _emit();
    }
  }

  void revealAllCurrentChildren() {
    if (steps.isEmpty) return;
    final step = currentStep;
    var changed = false;
    for (final cid in step.childIds) {
      if (_revealedChildIds.add(cid)) changed = true;
    }
    if (changed) _emit();
  }

  /// Primary Space / Next action: if current branch has veiled children,
  /// reveals them first (Feynman Active Recall); otherwise advances to next step!
  bool revealOrAdvance() {
    if (hasUnrevealedChildren) {
      revealAllCurrentChildren();
      return false; // Revealed in place
    }
    return next();
  }

  bool next() {
    if (!canGoNext) return false;
    _currentIndex++;
    _emit();
    return true;
  }

  bool previous() {
    if (!canGoPrevious) return false;
    _currentIndex--;
    _emit();
    return true;
  }

  void jumpTo(int index) {
    if (steps.isEmpty) return;
    final clamped = index.clamp(0, steps.length - 1);
    if (clamped == _currentIndex) return;
    _currentIndex = clamped;
    _emit();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
