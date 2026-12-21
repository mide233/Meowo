import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import '../memo/memo_detail_screen.dart';
import 'study_review_screen.dart';

/// Deterministic, damped force-directed layout engine for local knowledge graphs.
/// Zero external packages; runs smoothly at 60–120fps and auto-sleeps once
/// kinetic energy settles so idle CPU/GPU usage drops to 0%.
class KnowledgeGraphPhysics {
  KnowledgeGraphPhysics(this.graph) {
    final n = graph.nodes.length;
    positions = List<Offset>.filled(n, Offset.zero);
    velocities = List<Offset>.filled(n, Offset.zero);
    idToIndex = <String, int>{};
    for (var i = 0; i < n; i++) {
      idToIndex[graph.nodes[i].id] = i;
      // Golden-angle Vogel spiral gives an immediate, collision-free initial layout.
      final r = 72.0 * math.sqrt(i + 1.0);
      final theta = i * 2.399963229728653;
      positions[i] = Offset(r * math.cos(theta), r * math.sin(theta));
    }
    edgeIndices = [
      for (final e in graph.edges)
        if (idToIndex.containsKey(e.source) && idToIndex.containsKey(e.target))
          (idToIndex[e.source]!, idToIndex[e.target]!, e.kind),
    ];
  }

  final KnowledgeGraphModel graph;
  late final List<Offset> positions;
  late final List<Offset> velocities;
  late final Map<String, int> idToIndex;
  late final List<(int, int, KnowledgeGraphEdgeKind)> edgeIndices;

  int? pinnedIndex;
  bool settled = false;
  int _stepCount = 0;

  /// Re-arms relaxation after user interaction (e.g. dragging or releasing a node).
  void wake() {
    settled = false;
    _stepCount = 0;
  }

  double nodeRadius(int i) {
    final node = graph.nodes[i];
    final base = switch (node.kind) {
      KnowledgeGraphNodeKind.book => 17.0,
      KnowledgeGraphNodeKind.note => 15.0,
      KnowledgeGraphNodeKind.deck => 14.0,
      KnowledgeGraphNodeKind.memo => 11.5,
      KnowledgeGraphNodeKind.tag => 10.5,
    };
    return base + math.min(node.degree, 12) * 1.05;
  }

  /// Advances one damped physics tick; returns total kinetic energy.
  double step({double dt = 0.016}) {
    final n = positions.length;
    if (n <= 1) {
      settled = true;
      return 0;
    }
    final forces = List<Offset>.filled(n, Offset.zero);

    // 1. Pairwise Coulomb repulsion (capped at 240 nodes => <= 28.6k pairs, <0.4ms).
    const repulsion = 14500.0;
    for (var i = 0; i < n; i++) {
      final pi = positions[i];
      for (var j = i + 1; j < n; j++) {
        final delta = pi - positions[j];
        final distSq = delta.dx * delta.dx + delta.dy * delta.dy + 64.0;
        final dist = math.sqrt(distSq);
        final mag = repulsion / distSq;
        final f = Offset(delta.dx / dist * mag, delta.dy / dist * mag);
        forces[i] += f;
        forces[j] -= f;
      }
    }

    // 2. Hooke spring attraction along edges.
    for (final (u, v, kind) in edgeIndices) {
      final delta = positions[v] - positions[u];
      final dist = math.max(1.0, delta.distance);
      final targetLen = switch (kind) {
        KnowledgeGraphEdgeKind.wikilink => 145.0,
        KnowledgeGraphEdgeKind.sourceRef => 135.0,
        KnowledgeGraphEdgeKind.flashcard => 150.0,
        KnowledgeGraphEdgeKind.tag => 118.0,
      };
      final k = kind == KnowledgeGraphEdgeKind.wikilink ? 0.14 : 0.10;
      final mag = (dist - targetLen) * k;
      final f = Offset(delta.dx / dist * mag, delta.dy / dist * mag);
      forces[u] += f;
      forces[v] -= f;
    }

    // 3. Soft center gravity so disconnected islands stay comfortably framed.
    const gravity = 0.016;
    const damping = 0.84;
    var energy = 0.0;
    for (var i = 0; i < n; i++) {
      if (i == pinnedIndex) {
        velocities[i] = Offset.zero;
        continue;
      }
      final g = -positions[i] * gravity;
      var v = (velocities[i] + (forces[i] + g) * (dt * 12.0)) * damping;
      final speed = v.distance;
      if (speed > 24.0) {
        v = v * (24.0 / speed);
      }
      velocities[i] = v;
      positions[i] += v;
      energy += v.dx * v.dx + v.dy * v.dy;
    }
    _stepCount++;
    if (_stepCount > 180 || (energy < 0.08 && _stepCount > 24)) {
      settled = true;
    }
    return energy;
  }

  /// Bounding box enclosing [indices] (or all nodes when omitted) with padding.
  Rect contentBounds([Iterable<int>? indices]) {
    if (positions.isEmpty) return const Rect.fromLTWH(-120, -120, 240, 240);
    var first = true;
    var minX = 0.0;
    var maxX = 0.0;
    var minY = 0.0;
    var maxY = 0.0;
    final target = (indices != null && indices.isNotEmpty)
        ? indices
        : Iterable<int>.generate(positions.length);
    for (final i in target) {
      if (i < 0 || i >= positions.length) continue;
      final p = positions[i];
      if (first) {
        minX = maxX = p.dx;
        minY = maxY = p.dy;
        first = false;
      } else {
        if (p.dx < minX) minX = p.dx;
        if (p.dx > maxX) maxX = p.dx;
        if (p.dy < minY) minY = p.dy;
        if (p.dy > maxY) maxY = p.dy;
      }
    }
    if (first) return const Rect.fromLTWH(-120, -120, 240, 240);
    return Rect.fromLTRB(minX - 90, minY - 90, maxX + 90, maxY + 90);
  }
}

/// Interactive local Knowledge Graph Explorer connecting Books, Notes, Memos,
/// Flomo `#tags`, Flashcard Decks, `sourceRef` backlinks, and `[[Wiki-Links]]`.
class KnowledgeGraphScreen extends StatefulWidget {
  const KnowledgeGraphScreen({
    super.key,
    required this.workspace,
    this.initialFocusNodeId,
    this.initialLocalOnly = false,
  });

  final WorkspaceController workspace;
  final String? initialFocusNodeId;
  final bool initialLocalOnly;

  @override
  State<KnowledgeGraphScreen> createState() => _KnowledgeGraphScreenState();
}

class _KnowledgeGraphScreenState extends State<KnowledgeGraphScreen>
    with SingleTickerProviderStateMixin {
  KnowledgeGraphModel? _graph;
  KnowledgeGraphPhysics? _physics;
  Object? _error;
  bool _loading = true;
  bool _opening = false;
  int _simVersion = 0;

  Ticker? _ticker;
  Offset _pan = Offset.zero;
  double _zoom = 1.0;
  double _scaleStartZoom = 1.0;
  Offset _scaleStartPan = Offset.zero;
  Offset _scaleStartFocal = Offset.zero;

  int? _selectedIndex;
  int? _dragNodeIndex;
  KnowledgeGraphNodeKind? _kindFilter;
  late bool _localOnly = widget.initialLocalOnly;
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();
  Size _viewportSize = Size.zero;
  bool _needsFit = true;
  Set<int> _cachedVisibleIndices = const {};

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    unawaited(_load());
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _rebuildVisibleIndices() {
    final graph = _graph;
    final phys = _physics;
    if (graph == null) {
      _cachedVisibleIndices = const {};
      return;
    }
    Set<int>? egoSet;
    if (_localOnly && _selectedIndex != null && phys != null) {
      egoSet = <int>{_selectedIndex!};
      for (final (u, v, _) in phys.edgeIndices) {
        if (u == _selectedIndex) egoSet.add(v);
        if (v == _selectedIndex) egoSet.add(u);
      }
    }
    final q = _searchQuery.trim().toLowerCase();
    final out = <int>{};
    for (var i = 0; i < graph.nodes.length; i++) {
      if (egoSet != null && !egoSet.contains(i)) continue;
      final n = graph.nodes[i];
      final keepAnchor =
          _localOnly && i == _selectedIndex && q.isEmpty;
      if (!keepAnchor && _kindFilter != null && n.kind != _kindFilter) {
        continue;
      }
      if (q.isNotEmpty && !n.label.toLowerCase().contains(q)) continue;
      out.add(i);
    }
    _cachedVisibleIndices = out;
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final graph = await widget.workspace.repository.getKnowledgeGraphAsync();
      if (!mounted) return;
      final physics = KnowledgeGraphPhysics(graph);
      // Pre-warm 32 physics iterations synchronously (<10ms) so the first frame
      // already looks organic and balanced.
      for (var i = 0; i < 32; i++) {
        physics.step();
      }
      int? initialSel;
      if (widget.initialFocusNodeId != null) {
        initialSel = physics.idToIndex[widget.initialFocusNodeId!];
      }
      setState(() {
        _graph = graph;
        _physics = physics;
        _selectedIndex = initialSel;
        if (initialSel == null) _localOnly = false;
        _loading = false;
        _needsFit = true;
        _simVersion++;
        _rebuildVisibleIndices();
      });
      if (!physics.settled && !(_ticker?.isActive ?? false)) {
        _ticker?.start();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  void _onTick(Duration _) {
    final phys = _physics;
    if (phys == null || !mounted) {
      _ticker?.stop();
      return;
    }
    phys.step();
    if (phys.settled && _dragNodeIndex == null) {
      _ticker?.stop();
    }
    setState(() => _simVersion++);
  }

  void _fitToViewport(Size size) {
    final phys = _physics;
    if (phys == null || size.isEmpty) return;
    final bounds = phys.contentBounds(_cachedVisibleIndices);
    final sx = (size.width * 0.86) / math.max(bounds.width, 1.0);
    final sy = (size.height * 0.80) / math.max(bounds.height, 1.0);
    final nextZoom = math.min(sx, sy).clamp(0.42, 1.45);
    final center = bounds.center;
    _zoom = nextZoom;
    _pan = Offset(
      size.width * 0.5 - center.dx * nextZoom,
      size.height * 0.48 - center.dy * nextZoom,
    );
    _needsFit = false;
  }

  Offset _screenToWorld(Offset screen) =>
      Offset((screen.dx - _pan.dx) / _zoom, (screen.dy - _pan.dy) / _zoom);

  int? _hitTestNode(Offset screenPos) {
    final phys = _physics;
    if (phys == null) return null;
    final world = _screenToWorld(screenPos);
    final hitPad = 14.0 / math.max(_zoom, 0.35);
    for (var i = phys.positions.length - 1; i >= 0; i--) {
      if (!_cachedVisibleIndices.contains(i)) continue;
      final r = phys.nodeRadius(i) + hitPad;
      if ((phys.positions[i] - world).distance <= r) return i;
    }
    return null;
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || _physics == null) return;
    final factor = math.exp(-event.scrollDelta.dy * 0.0018);
    final nextZoom = (_zoom * factor).clamp(0.28, 3.2);
    final focalWorld = _screenToWorld(event.localPosition);
    setState(() {
      _zoom = nextZoom;
      _pan = Offset(
        event.localPosition.dx - focalWorld.dx * nextZoom,
        event.localPosition.dy - focalWorld.dy * nextZoom,
      );
    });
  }

  void _handleScaleStart(ScaleStartDetails details) {
    final phys = _physics;
    if (phys == null) return;
    // Always baseline scale/pan state so adding a 2nd finger mid-drag never teleports.
    _scaleStartZoom = _zoom;
    _scaleStartPan = _pan;
    _scaleStartFocal = details.localFocalPoint;
    if (details.pointerCount == 1) {
      final hit = _hitTestNode(details.localFocalPoint);
      if (hit != null) {
        _dragNodeIndex = hit;
        phys.pinnedIndex = hit;
        phys.wake();
        if (!(_ticker?.isActive ?? false)) _ticker?.start();
        setState(() {
          _selectedIndex = hit;
          _rebuildVisibleIndices();
        });
        return;
      }
    }
    _dragNodeIndex = null;
    phys.pinnedIndex = null;
  }

  void _handleScaleUpdate(ScaleUpdateDetails details) {
    final phys = _physics;
    if (phys == null) return;
    if (_dragNodeIndex != null && details.pointerCount == 1) {
      phys.positions[_dragNodeIndex!] = _screenToWorld(details.localFocalPoint);
      phys.velocities[_dragNodeIndex!] = Offset.zero;
      setState(() => _simVersion++);
      return;
    }
    if (_dragNodeIndex != null) {
      // Transitioning from 1-finger node drag into 2-finger pinch: re-baseline cleanly.
      phys.pinnedIndex = null;
      _dragNodeIndex = null;
      _scaleStartZoom = _zoom;
      _scaleStartPan = _pan;
      _scaleStartFocal = details.localFocalPoint;
      return;
    }
    final nextZoom = (_scaleStartZoom * details.scale).clamp(0.28, 3.2);
    final focalWorld = Offset(
      (_scaleStartFocal.dx - _scaleStartPan.dx) / _scaleStartZoom,
      (_scaleStartFocal.dy - _scaleStartPan.dy) / _scaleStartZoom,
    );
    setState(() {
      _zoom = nextZoom;
      _pan = Offset(
        details.localFocalPoint.dx - focalWorld.dx * nextZoom,
        details.localFocalPoint.dy - focalWorld.dy * nextZoom,
      );
    });
  }

  void _handleScaleEnd(ScaleEndDetails _) {
    final phys = _physics;
    if (phys != null && _dragNodeIndex != null) {
      phys.pinnedIndex = null;
      _dragNodeIndex = null;
      phys.wake();
      if (!(_ticker?.isActive ?? false)) _ticker?.start();
    }
  }

  void _handleTapUp(TapUpDetails details) {
    final hit = _hitTestNode(details.localPosition);
    setState(() {
      _selectedIndex = hit;
      if (hit == null && _localOnly) {
        _localOnly = false;
      }
      _rebuildVisibleIndices();
    });
  }

  Future<void> _openSelectedNode(KnowledgeGraphNode node) async {
    if (_opening) return;
    _opening = true;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.l10n;
    try {
      switch (node.kind) {
        case KnowledgeGraphNodeKind.book:
        case KnowledgeGraphNodeKind.note:
          await widget.workspace.openDocument(node.entityId);
          if (mounted) nav.popUntil((r) => r.isFirst);
        case KnowledgeGraphNodeKind.memo:
          await nav.push<void>(
            MaterialPageRoute<void>(
              builder: (_) => MemoDetailScreen(
                workspace: widget.workspace,
                memoId: node.entityId,
              ),
            ),
          );
          if (mounted) unawaited(_load());
        case KnowledgeGraphNodeKind.tag:
          if (widget.workspace.activeTab != null) {
            await widget.workspace.showLibrary();
          }
          widget.workspace.memoController.setTag(node.entityId);
          widget.workspace.setHomeSection(HomeSection.memo);
          if (mounted) nav.popUntil((r) => r.isFirst);
        case KnowledgeGraphNodeKind.deck:
          await nav.push<void>(
            MaterialPageRoute<void>(
              builder: (_) => StudyReviewScreen(
                workspace: widget.workspace,
                initialDeck: node.entityId,
              ),
            ),
          );
          if (mounted) unawaited(_load());
      }
    } catch (e) {
      if (mounted) {
        messenger
          ?..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(describeError(l10n, e))));
      }
    } finally {
      _opening = false;
    }
  }

  String _kindLabel(AppLocalizations l10n, KnowledgeGraphNodeKind kind) =>
      switch (kind) {
        KnowledgeGraphNodeKind.book => l10n.workspaceHealthBooks,
        KnowledgeGraphNodeKind.note => l10n.workspaceHealthNotes,
        KnowledgeGraphNodeKind.memo => l10n.backlinksMemos,
        KnowledgeGraphNodeKind.tag => l10n.knowledgeGraphFilterTags,
        KnowledgeGraphNodeKind.deck => l10n.knowledgeGraphFilterDecks,
      };

  IconData _kindIcon(KnowledgeGraphNodeKind kind) => switch (kind) {
    KnowledgeGraphNodeKind.book => Icons.menu_book_outlined,
    KnowledgeGraphNodeKind.note => Icons.description_outlined,
    KnowledgeGraphNodeKind.memo => Icons.chat_bubble_outline_rounded,
    KnowledgeGraphNodeKind.tag => Icons.tag_rounded,
    KnowledgeGraphNodeKind.deck => Icons.style_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final graph = _graph;
    final phys = _physics;
    final visibleIndices = _cachedVisibleIndices;
    final selectedNode =
        (graph != null &&
                _selectedIndex != null &&
                _selectedIndex! >= 0 &&
                _selectedIndex! < graph.nodes.length &&
                visibleIndices.contains(_selectedIndex!))
            ? graph.nodes[_selectedIndex!]
            : null;

    return Scaffold(
      key: const ValueKey('knowledge-graph-screen'),
      backgroundColor: MeowoSurface.pageColor(scheme),
      appBar: AppBar(
        backgroundColor: MeowoSurface.chromeColor(scheme),
        surfaceTintColor: Colors.transparent,
        title: Text(l10n.knowledgeGraphTitle),
        actions: [
          IconButton(
            key: const ValueKey('knowledge-graph-recenter'),
            tooltip: l10n.knowledgeGraphRecenter,
            onPressed: phys == null
                ? null
                : () => setState(() => _fitToViewport(_viewportSize)),
            icon: const Icon(Icons.center_focus_strong_outlined),
          ),
          IconButton(
            tooltip: l10n.retry,
            onPressed: _loading ? null : () => unawaited(_load()),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          // Filter & Search bar (overflow-proof at 200% text scaling)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
            child: Column(
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 40),
                  child: TextField(
                    key: const ValueKey('knowledge-graph-search'),
                    controller: _searchCtrl,
                    onChanged: (v) => setState(() {
                      _searchQuery = v;
                      _rebuildVisibleIndices();
                    }),
                    decoration: InputDecoration(
                      hintText: l10n.knowledgeGraphSearchHint,
                      prefixIcon: const Icon(Icons.search, size: 18),
                      suffixIcon: _searchQuery.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close, size: 16),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() {
                                  _searchQuery = '';
                                  _rebuildVisibleIndices();
                                });
                              },
                            ),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      if (_selectedIndex != null)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(end: 6),
                          child: FilterChip(
                            key: const ValueKey('graph-filter-local'),
                            visualDensity: VisualDensity.compact,
                            avatar: const Icon(Icons.radar_rounded, size: 14),
                            label: Text(l10n.knowledgeGraphLocalOnly),
                            selected: _localOnly,
                            onSelected: (v) => setState(() {
                              _localOnly = v;
                              _rebuildVisibleIndices();
                              if (_viewportSize.width > 0) {
                                _fitToViewport(_viewportSize);
                              }
                            }),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 6),
                        child: ChoiceChip(
                          key: const ValueKey('graph-filter-all'),
                          visualDensity: VisualDensity.compact,
                          label: Text(l10n.knowledgeGraphFilterAll),
                          selected: _kindFilter == null,
                          onSelected: (_) => setState(() {
                            _kindFilter = null;
                            _rebuildVisibleIndices();
                          }),
                        ),
                      ),
                      for (final kind in KnowledgeGraphNodeKind.values)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(end: 6),
                          child: ChoiceChip(
                            key: ValueKey('graph-filter-${kind.name}'),
                            visualDensity: VisualDensity.compact,
                            avatar: Icon(_kindIcon(kind), size: 14),
                            label: Text(_kindLabel(l10n, kind)),
                            selected: _kindFilter == kind,
                            onSelected: (_) => setState(() {
                              _kindFilter = kind;
                              _rebuildVisibleIndices();
                            }),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading && graph == null
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                : _error != null && graph == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(describeError(l10n, _error!)),
                    ),
                  )
                : (graph == null || graph.nodes.isEmpty)
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.hub_outlined,
                            size: 44,
                            color: scheme.onSurfaceVariant.withValues(
                              alpha: 0.55,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            l10n.knowledgeGraphEmpty,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final size = constraints.biggest;
                      _viewportSize = size;
                      if (_needsFit && !size.isEmpty) {
                        _fitToViewport(size);
                      }
                      final textDir = Directionality.of(context);
                      return Stack(
                        children: [
                          Positioned.fill(
                            child: Semantics(
                              label: l10n.knowledgeGraphTitle,
                              child: Listener(
                                onPointerSignal: _handlePointerSignal,
                                child: GestureDetector(
                                  key: const ValueKey('knowledge-graph-canvas'),
                                  behavior: HitTestBehavior.opaque,
                                  onTapUp: _handleTapUp,
                                  onScaleStart: _handleScaleStart,
                                  onScaleUpdate: _handleScaleUpdate,
                                  onScaleEnd: _handleScaleEnd,
                                  child: RepaintBoundary(
                                    child: CustomPaint(
                                      painter: _KnowledgeGraphPainter(
                                        physics: phys!,
                                        simVersion: _simVersion,
                                        visibleIndices: visibleIndices,
                                        selectedIndex: _selectedIndex,
                                        pan: _pan,
                                        zoom: _zoom,
                                        scheme: scheme,
                                        textDirection: textDir,
                                      ),
                                      size: Size.infinite,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (selectedNode != null)
                            Positioned(
                              left: 14,
                              right: 14,
                              bottom: 14,
                              child: SafeArea(
                                top: false,
                                child: Container(
                                  key: const ValueKey('knowledge-graph-card'),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: MeowoSurface.floatingColor(scheme),
                                    borderRadius: BorderRadius.circular(
                                      MeowoRadius.lg,
                                    ),
                                    border: MeowoSurface.hairlineBorder(
                                      context,
                                      strong: true,
                                    ),
                                    boxShadow: MeowoSurface.elevatedShadows(
                                      context,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      CircleAvatar(
                                        radius: 18,
                                        backgroundColor:
                                            scheme.primaryContainer,
                                        child: Icon(
                                          _kindIcon(selectedNode.kind),
                                          size: 18,
                                          color: scheme.onPrimaryContainer,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              selectedNode.label,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .titleSmall
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                            ),
                                            Text(
                                              '${_kindLabel(l10n, selectedNode.kind)} · ${l10n.knowledgeGraphConnections(selectedNode.degree)}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .labelSmall
                                                  ?.copyWith(
                                                    color: scheme
                                                        .onSurfaceVariant,
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      FilledButton(
                                        key: const ValueKey(
                                          'knowledge-graph-open-btn',
                                        ),
                                        onPressed: () => unawaited(
                                          _openSelectedNode(selectedNode),
                                        ),
                                        child: Text(
                                          l10n.knowledgeGraphOpenNode,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _KnowledgeGraphPainter extends CustomPainter {
  const _KnowledgeGraphPainter({
    required this.physics,
    required this.simVersion,
    required this.visibleIndices,
    required this.selectedIndex,
    required this.pan,
    required this.zoom,
    required this.scheme,
    required this.textDirection,
  });

  final KnowledgeGraphPhysics physics;
  final int simVersion;
  final Set<int> visibleIndices;
  final int? selectedIndex;
  final Offset pan;
  final double zoom;
  final ColorScheme scheme;
  final TextDirection textDirection;

  Color get _deckColor => scheme.brightness == Brightness.dark
      ? const Color(0xFFB8A8FF)
      : const Color(0xFF5E4DB2);

  Color _nodeColor(KnowledgeGraphNodeKind kind) => switch (kind) {
    KnowledgeGraphNodeKind.book => scheme.primary,
    KnowledgeGraphNodeKind.note => scheme.tertiary,
    KnowledgeGraphNodeKind.memo => scheme.secondary,
    KnowledgeGraphNodeKind.tag => scheme.outline,
    KnowledgeGraphNodeKind.deck => _deckColor,
  };

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(pan.dx, pan.dy);
    canvas.scale(zoom, zoom);

    // Compute 1-hop neighborhood of selected node.
    final neighbors = <int>{};
    if (selectedIndex != null) {
      neighbors.add(selectedIndex!);
      for (final (u, v, _) in physics.edgeIndices) {
        if (u == selectedIndex) neighbors.add(v);
        if (v == selectedIndex) neighbors.add(u);
      }
    }

    // 1. Draw edges.
    final isDark = scheme.brightness == Brightness.dark;
    for (final (u, v, kind) in physics.edgeIndices) {
      if (!visibleIndices.contains(u) || !visibleIndices.contains(v)) continue;
      final isHighlighted =
          selectedIndex != null && (u == selectedIndex || v == selectedIndex);
      final dimmed = selectedIndex != null && !isHighlighted;
      final color = switch (kind) {
        KnowledgeGraphEdgeKind.wikilink => scheme.primary,
        KnowledgeGraphEdgeKind.sourceRef => scheme.tertiary,
        KnowledgeGraphEdgeKind.flashcard => _deckColor,
        KnowledgeGraphEdgeKind.tag => scheme.outline,
      };
      final paint = Paint()
        ..color = color.withValues(
          alpha: dimmed
              ? 0.12
              : (isHighlighted ? 0.88 : (isDark ? 0.54 : 0.40)),
        )
        ..strokeWidth = (isHighlighted ? 2.2 : 1.2) / math.max(zoom, 0.5)
        ..style = PaintingStyle.stroke;
      canvas.drawLine(physics.positions[u], physics.positions[v], paint);
    }

    // 2. Draw all node circles first so no circle ever occludes a label.
    for (var i = 0; i < physics.graph.nodes.length; i++) {
      if (!visibleIndices.contains(i)) continue;
      final node = physics.graph.nodes[i];
      final pos = physics.positions[i];
      final r = physics.nodeRadius(i);
      final isSelected = i == selectedIndex;
      final isNeighbor = neighbors.contains(i);
      final dimmed = selectedIndex != null && !isNeighbor;
      final base = _nodeColor(node.kind);

      if (isSelected) {
        canvas.drawCircle(
          pos,
          r + 5.5,
          Paint()..color = base.withValues(alpha: 0.22),
        );
      }

      canvas.drawCircle(
        pos,
        r,
        Paint()..color = base.withValues(alpha: dimmed ? 0.18 : 0.92),
      );
      canvas.drawCircle(
        pos,
        r,
        Paint()
          ..color = scheme.surface.withValues(alpha: dimmed ? 0.35 : 0.9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected ? 2.4 : 1.4,
      );
    }

    // 3. Draw crisp labels in a dedicated top pass with subtle surface halo pills.
    final showLabels = zoom >= 0.48 || physics.graph.nodes.length <= 28;
    final haloColor = MeowoSurface.pageColor(scheme).withValues(alpha: 0.82);
    for (var i = 0; i < physics.graph.nodes.length; i++) {
      if (!visibleIndices.contains(i)) continue;
      final isSelected = i == selectedIndex;
      final isNeighbor = neighbors.contains(i);
      if (!(showLabels || isSelected || isNeighbor)) continue;
      final node = physics.graph.nodes[i];
      final pos = physics.positions[i];
      final r = physics.nodeRadius(i);
      final dimmed = selectedIndex != null && !isNeighbor;
      final maxChars = isSelected ? 22 : 12;
      final chars = node.label.characters;
      final text = chars.length > maxChars
          ? '${chars.take(maxChars - 1)}…'
          : node.label;
      final targetScreenPx = isSelected ? 12.5 : 10.5;
      final worldFontSize = (targetScreenPx / zoom).clamp(7.5, 22.0);
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: scheme.onSurface.withValues(
              alpha: dimmed ? 0.22 : (isSelected ? 1.0 : 0.88),
            ),
            fontSize: worldFontSize,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        textDirection: textDirection,
        maxLines: 1,
      )..layout();
      final labelTop = pos.dy + r + 5;
      final labelLeft = pos.dx - tp.width * 0.5;
      if (!dimmed) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(labelLeft - 4, labelTop - 1.5, tp.width + 8, tp.height + 3),
            const Radius.circular(6),
          ),
          Paint()..color = haloColor,
        );
      }
      tp.paint(canvas, Offset(labelLeft, labelTop));
      tp.dispose();
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _KnowledgeGraphPainter old) =>
      old.simVersion != simVersion ||
      old.selectedIndex != selectedIndex ||
      old.pan != pan ||
      old.zoom != zoom ||
      old.scheme != scheme ||
      old.textDirection != textDirection ||
      !setEquals(old.visibleIndices, visibleIndices);
}
