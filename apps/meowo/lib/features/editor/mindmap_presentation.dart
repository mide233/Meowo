import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../../core/models.dart';
import '../study/cloze_card.dart';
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

String _extractNodeBody(CanvasElement el) {
  if (el is! TextElement) return '';
  final kept = <String>[];
  for (final rawLine in el.markdown.split('\n')) {
    final trimmed = rawLine.trim();
    if (trimmed.isEmpty) continue;
    if (trimmed.startsWith('[[') && trimmed.endsWith(']]')) continue;
    kept.add(trimmed);
  }
  return kept.join(' ').trim();
}

String _extractNodeMarkdown(CanvasElement el) {
  if (el is! TextElement) return '';
  final kept = <String>[];
  for (final rawLine in el.markdown.split('\n')) {
    final trimmed = rawLine.trim();
    if (trimmed.startsWith('[[') && trimmed.endsWith(']]')) continue;
    kept.add(rawLine);
  }
  return kept.join('\n').trim();
}

/// Protected ranges (fenced code blocks, inline backticks, display/inline
/// LaTeX math, and `[[wiki-links]]`) where `**...**` must never be mistaken
/// for a bold concept term in Cloze extraction.
List<({int start, int end})> _findClozeProtectedRanges(String text) {
  final ranges = <({int start, int end})>[];
  var i = 0;
  var atLineStart = true;
  while (i < text.length) {
    if (atLineStart) {
      var ws = i;
      while (ws < text.length && text[ws] == ' ' && ws - i < 3) {
        ws++;
      }
      if (ws + 2 < text.length &&
          (text[ws] == '`' || text[ws] == '~') &&
          text[ws + 1] == text[ws] &&
          text[ws + 2] == text[ws]) {
        final fenceCh = text[ws];
        var run = 0;
        while (ws + run < text.length && text[ws + run] == fenceCh) {
          run++;
        }
        final nl = text.indexOf('\n', ws + run);
        if (nl < 0) {
          ranges.add((start: i, end: text.length));
          break;
        }
        var scan = nl + 1;
        var closeEnd = text.length;
        while (scan < text.length) {
          final nextNl = text.indexOf('\n', scan);
          final lineEnd = nextNl < 0 ? text.length : nextNl;
          var line = text.substring(scan, lineEnd);
          if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
          final trimmed = line.trimLeft();
          if (trimmed.startsWith(fenceCh * run)) {
            var cRun = 0;
            while (cRun < trimmed.length && trimmed[cRun] == fenceCh) {
              cRun++;
            }
            if (cRun >= run && trimmed.substring(cRun).trim().isEmpty) {
              closeEnd = nextNl < 0 ? text.length : nextNl + 1;
              break;
            }
          }
          if (nextNl < 0) break;
          scan = nextNl + 1;
        }
        ranges.add((start: i, end: closeEnd));
        i = closeEnd;
        atLineStart = true;
        continue;
      }
    }
    final ch = text[i];
    if (ch == r'\' && i + 1 < text.length) {
      i += 2;
      atLineStart = false;
      continue;
    }
    if (ch == '`') {
      var ticks = 0;
      while (i + ticks < text.length && text[i + ticks] == '`') {
        ticks++;
      }
      final closeIdx = text.indexOf('`' * ticks, i + ticks);
      if (closeIdx >= 0) {
        final end = closeIdx + ticks;
        ranges.add((start: i, end: end));
        i = end;
        atLineStart = false;
        continue;
      }
      i += ticks;
      atLineStart = false;
      continue;
    }
    if (ch == r'$') {
      final isDisplay = i + 1 < text.length && text[i + 1] == r'$';
      final delim = isDisplay ? r'$$' : r'$';
      final searchFrom = i + delim.length;
      final closeIdx = text.indexOf(delim, searchFrom);
      if (closeIdx > searchFrom) {
        final end = closeIdx + delim.length;
        ranges.add((start: i, end: end));
        i = end;
        atLineStart = false;
        continue;
      }
    }
    if (ch == '[' && i + 1 < text.length && text[i + 1] == '[') {
      final closeIdx = text.indexOf(']]', i + 2);
      if (closeIdx > i + 2) {
        final end = closeIdx + 2;
        ranges.add((start: i, end: end));
        i = end;
        atLineStart = false;
        continue;
      }
    }
    atLineStart = ch == '\n';
    i++;
  }
  return ranges;
}

bool _overlapsProtected(
  int start,
  int end,
  List<({int start, int end})> protected,
) {
  for (final r in protected) {
    if (start < r.end && end > r.start) return true;
  }
  return false;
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

/// A synthesized FSRS-5 flashcard draft extracted from a Mindmap branch.
class MindmapQuizDraft {
  const MindmapQuizDraft({
    required this.frontMarkdown,
    required this.backMarkdown,
    required this.sourceRef,
    this.isCloze = false,
  });

  final String frontMarkdown;
  final String backMarkdown;
  final SourceRef sourceRef;
  final bool isCloze;
}

String _normCardFp(String s) =>
    s.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();

/// Synthesizes idempotent FSRS-5 flashcard drafts from the Mindmap on [page]:
/// 1. Parent → Children recall cards (testing structural hierarchy & key points).
/// 2. Automatic `{{c1::...}}` Cloze cards from bolded `**term**` concepts on
///    leaf/excerpt cards!
///
/// Pass [existingFronts] (normalized or raw fronts already in the deck) to skip
/// duplicates cleanly.
List<MindmapQuizDraft> synthesizeMindmapQuizDrafts(
  PageModel page, {
  required String documentId,
  required String documentTitle,
  String? startRootId,
  Set<String> hiddenIds = const {},
  Iterable<String> existingFronts = const [],
  int maxCards = 60,
}) {
  final tour = buildMindmapTour(
    page,
    startRootId: startRootId,
    hiddenIds: hiddenIds,
  );
  if (tour.isEmpty) return const [];
  final graph = MindmapGraph.fromPage(page);
  final seenFronts = <String>{
    for (final f in existingFronts) _normCardFp(f),
  };
  final drafts = <MindmapQuizDraft>[];
  final cleanTitle =
      documentTitle.trim().isEmpty ? 'Study Board' : documentTitle.trim();
  final baseRef = SourceRef(
    documentId: documentId,
    documentTitle: cleanTitle,
    pageIndex: page.index,
  );

  // 1. Structural recall cards: parent heading -> children bullet summary.
  for (final step in tour) {
    if (drafts.length >= maxCards) break;
    if (!step.hasChildren) continue;
    final childSummaries = <String>[];
    for (final cid in step.childIds) {
      final childEl = graph.cardsById[cid];
      if (childEl == null) continue;
      final body = _extractNodeBody(childEl);
      if (body.isNotEmpty) {
        final compact = body.length > 260 ? '${body.substring(0, 260)}…' : body;
        childSummaries.add('- $compact');
      }
    }
    if (childSummaries.isEmpty) continue;
    final crumb = step.breadcrumb.length > 1
        ? step.breadcrumb.take(step.breadcrumb.length - 1).join(' › ')
        : cleanTitle;
    final front =
        '**$crumb**\n\n### ${step.title}\n\n*(${childSummaries.length} key point${childSummaries.length == 1 ? '' : 's'})*';
    final back = childSummaries.join('\n');
    final fp = _normCardFp(front);
    if (!seenFronts.add(fp)) continue;
    drafts.add(
      MindmapQuizDraft(
        frontMarkdown: front,
        backMarkdown: back,
        sourceRef: baseRef,
      ),
    );
  }

  // 2. Cloze extraction from bold `**key term**` spans on cards (skipping
  // fenced code blocks, inline backticks, LaTeX math, and [[wiki-links]]).
  // All extracted terms on a card share `c1` so Study Hub quizzes every blank
  // cleanly on a single card without leaving `c2`/`c3` permanently unquizzed.
  final boldRegex = RegExp(r'\*\*([^*\n]{2,48})\*\*');
  for (final step in tour) {
    if (drafts.length >= maxCards) break;
    final el = graph.cardsById[step.nodeId];
    if (el is! TextElement) continue;
    final body = _extractNodeMarkdown(el);
    if (body.length < 18 || body.contains('{{c')) continue;
    final protected = _findClozeProtectedRanges(body);
    final matches = [
      for (final m in boldRegex.allMatches(body))
        if (!_overlapsProtected(m.start, m.end, protected) &&
            m.group(1)!.trim().isNotEmpty)
          m,
    ];
    if (matches.isEmpty) continue;
    var clozeText = body;
    var replaced = 0;
    // Replace up to 3 bold spans from back to front so offsets stay exact.
    final picked = matches.take(3).toList();
    for (var i = picked.length - 1; i >= 0; i--) {
      final m = picked[i];
      final term = m.group(1)!.trim();
      final token = formatClozeDeletion(term, index: 1);
      clozeText = clozeText.replaceRange(m.start, m.end, token);
      replaced++;
    }
    if (replaced == 0) continue;
    final front = '**${step.breadcrumb.first}**\n\n$clozeText';
    final fp = _normCardFp(front);
    if (!seenFronts.add(fp)) continue;
    drafts.add(
      MindmapQuizDraft(
        frontMarkdown: front,
        backMarkdown: body,
        sourceRef: baseRef,
        isCloze: true,
      ),
    );
  }

  return List.unmodifiable(drafts);
}
