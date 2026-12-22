part of 'reader_sheets.dart';

// Outline / table of contents
// ---------------------------------------------------------------------------

class OutlineSheet extends StatefulWidget {
  const OutlineSheet({
    super.key,
    required this.controller,
    this.embedded = false,
    this.keepOpenOnNavigate = false,
    this.onSynthesizeMindmap,
  });

  final EditorController controller;
  final bool embedded;
  final bool keepOpenOnNavigate;
  final SynthesizeMindmapCallback? onSynthesizeMindmap;

  @override
  State<OutlineSheet> createState() => _OutlineSheetState();
}

class _OutlineNodeEntry {
  const _OutlineNodeEntry({
    required this.path,
    required this.node,
  });

  final String path;
  final BookOutlineNode node;
}

class _OutlineSheetState extends State<OutlineSheet> {
  final Set<String> _expanded = {};
  final TextEditingController _filterController = TextEditingController();
  String _filterQuery = '';
  String? _actionError;
  bool _synthesizing = false;

  EditorController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    unawaited(controller.loadReaderInfo());
  }

  @override
  void didUpdateWidget(covariant OutlineSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _expanded.clear();
      _filterController.clear();
      _filterQuery = '';
      _actionError = null;
      unawaited(controller.loadReaderInfo());
    }
  }

  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }

  bool _nodeOrDescendantMatches(BookOutlineNode node, String lowerQuery) {
    if (node.title.toLowerCase().contains(lowerQuery)) return true;
    for (final child in node.children) {
      if (_nodeOrDescendantMatches(child, lowerQuery)) return true;
    }
    return false;
  }

  List<_OutlineNodeEntry> _visibleEntries(
    List<BookOutlineNode> nodes, {
    String prefix = '',
    String lowerQuery = '',
  }) {
    final entries = <_OutlineNodeEntry>[];
    final filtering = lowerQuery.isNotEmpty;
    for (var i = 0; i < nodes.length; i++) {
      final node = nodes[i];
      if (filtering && !_nodeOrDescendantMatches(node, lowerQuery)) continue;
      entries.add(_OutlineNodeEntry(path: '$prefix$i', node: node));
    }
    return entries;
  }

  void _toggleExpanded(String path) {
    setState(() {
      if (!_expanded.add(path)) {
        _expanded.remove(path);
      }
    });
  }

  Widget _buildNodeSubtree(
    BuildContext context, {
    required _OutlineNodeEntry entry,
    required int depth,
    required String lowerQuery,
    required int? currentSource,
    required Map<int, int> sourceToDocIndex,
    required AppLocalizations l10n,
    required ColorScheme scheme,
    required bool reduced,
  }) {
    final node = entry.node;
    final path = entry.path;
    final filtering = lowerQuery.isNotEmpty;
    final visibleChildren = node.children.isEmpty
        ? const <_OutlineNodeEntry>[]
        : _visibleEntries(
            node.children,
            prefix: '$path/',
            lowerQuery: lowerQuery,
          );
    final hasChildren = visibleChildren.isNotEmpty;
    final expanded = filtering ? hasChildren : _expanded.contains(path);
    final selected =
        node.pageIndex != null && node.pageIndex == currentSource;
    final title = node.title.trim().isEmpty ? l10n.untitled : node.title;
    final docIndex = node.pageIndex == null
        ? -1
        : (sourceToDocIndex[node.pageIndex!] ?? -1);
    final clampedDepth = math.min(depth, 6);

    final rowTile = Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: AnimatedContainer(
        duration: reduced ? Duration.zero : MeowoMotion.enterFast,
        curve: MeowoMotion.standard,
        decoration: BoxDecoration(
          color: selected
              ? scheme.primaryContainer.withValues(alpha: 0.55)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('outline-node-$path'),
            onTap: () {
              if (node.pageIndex == null && node.uri.isEmpty && hasChildren) {
                _toggleExpanded(path);
              } else {
                unawaited(_activate(node));
              }
            },
            child: Padding(
              padding: EdgeInsetsDirectional.only(
                start: 4 + clampedDepth * 16,
                end: 10,
                top: 2,
                bottom: 2,
              ),
              child: Row(
                children: [
                  if (hasChildren)
                    IconButton(
                      key: ValueKey('outline-toggle-$path'),
                      tooltip: expanded
                          ? l10n.outlineCollapse
                          : l10n.outlineExpand,
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _toggleExpanded(path),
                      icon: AnimatedRotation(
                        turns: expanded ? 0.25 : 0.0,
                        duration: reduced
                            ? Duration.zero
                            : const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                        child: const Icon(
                          Icons.chevron_right,
                          size: MeowoIconSize.sm,
                        ),
                      ),
                    )
                  else
                    const SizedBox(width: 36),
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: selected,
                      label: title,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        child: ExcludeSemantics(
                          child: Text(
                            title,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: MeowoType.labelStyle(
                              selected
                                  ? scheme.onPrimaryContainer
                                  : scheme.onSurface,
                              weight: selected
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (docIndex >= 0)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 120),
                        child: Text(
                          controller.pageLabelOrNumber(docIndex),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeowoType.captionStyle(
                            selected ? scheme.primary : scheme.onSurfaceVariant,
                            weight: selected
                                ? FontWeight.w600
                                : FontWeight.w400,
                            tabularFigures: true,
                          ),
                        ),
                      ),
                    ),
                  if (node.pageIndex == null && node.uri.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Icon(
                        Icons.open_in_new,
                        size: MeowoIconSize.xs,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (!hasChildren) return rowTile;

    final guideStart = 21.0 + clampedDepth * 16.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        rowTile,
        MeowoReveal(
          visible: expanded,
          axis: Axis.vertical,
          alignment: Alignment.topCenter,
          slideOffset: const Offset(0, -0.05),
          enterDuration: const Duration(milliseconds: 210),
          exitDuration: const Duration(milliseconds: 160),
          child: expanded
              ? Stack(
                  children: [
                    PositionedDirectional(
                      start: guideStart,
                      top: 4,
                      bottom: 6,
                      width: 1,
                      child: IgnorePointer(
                        child: ColoredBox(
                          color: scheme.outlineVariant.withValues(alpha: 0.45),
                        ),
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final child in visibleChildren)
                          _buildNodeSubtree(
                            context,
                            entry: child,
                            depth: depth + 1,
                            lowerQuery: lowerQuery,
                            currentSource: currentSource,
                            sourceToDocIndex: sourceToDocIndex,
                            l10n: l10n,
                            scheme: scheme,
                            reduced: reduced,
                          ),
                      ],
                    ),
                  ],
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }

  Future<void> _activate(BookOutlineNode node) async {
    setState(() => _actionError = null);
    if (node.pageIndex != null) {
      final origin = controller.pageIndex;
      final navigated = await controller.goToSourcePage(node.pageIndex!);
      if (!mounted) return;
      if (navigated) {
        if (controller.pageIndex != origin) {
          controller.recordJumpOrigin(origin);
        }
        if (!widget.keepOpenOnNavigate &&
            (ModalRoute.of(context)?.isCurrent ?? false)) {
          Navigator.of(context).pop();
        }
      } else {
        setState(() {
          _actionError = controller.saveStatus == SaveStatus.failed
              ? context.l10n.saveFailedBody
              : context.l10n.errorGeneric;
        });
      }
      return;
    }
    if (node.uri.isNotEmpty) {
      await showExternalLinkDialog(context, node.uri);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final body = ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final errorCode = controller.readerInfoError;
        if (errorCode != null) {
          return _centeredState(
            icon: Icons.error_outline,
            iconColor: scheme.error,
            title: errorCodeText(l10n, errorCode),
            body: '',
            action: OutlinedButton.icon(
              key: const ValueKey('outline-retry'),
              onPressed: () =>
                  unawaited(controller.loadReaderInfo(refresh: true)),
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(l10n.retry),
            ),
          );
        }
        final info = controller.readerInfo;
        if (info == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (!info.available) {
          final reason = info.reason.isEmpty
              ? ''
              : fallbackReasonText(l10n, info.reason);
          return _centeredState(
            icon: Icons.info_outline,
            iconColor: scheme.outline,
            title: l10n.readerUnavailableTitle,
            body: reason.isEmpty || reason == l10n.fallbackUnknown
                ? l10n.readerUnavailableBody
                : '${l10n.readerUnavailableBody}\n$reason',
          );
        }
        if (info.outline.isEmpty) {
          return _centeredState(
            icon: Icons.toc,
            iconColor: scheme.outline,
            title: l10n.outlineEmpty,
            body: l10n.outlineEmptyBody,
          );
        }
        final lowerQuery = _filterQuery.trim().toLowerCase();
        final roots = _visibleEntries(info.outline, lowerQuery: lowerQuery);
        final currentSource = controller.currentSourceIndex;
        final sourceToDocIndex = <int, int>{};
        for (var i = 0; i < controller.pages.length; i++) {
          final page = controller.pages[i];
          if (!page.isNotePage && page.sourceIndex != null) {
            sourceToDocIndex.putIfAbsent(page.sourceIndex!, () => i);
          }
        }
        final reduced = MeowoMotion.reduce(context);
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: MeowoPillSearchField(
                fieldKey: const ValueKey('outline-filter-field'),
                controller: _filterController,
                hintText: l10n.outlineFilterHint,
                clearTooltip: l10n.searchClear,
                clearButtonKey: const ValueKey('outline-filter-clear'),
                fillColor: MeowoSurface.blockColor(scheme),
                height: MeowoControl.compactHeight,
                fontSize: MeowoType.label,
                onChanged: (value) {
                  setState(() => _filterQuery = value);
                },
                onClear: () {
                  _filterController.clear();
                  setState(() => _filterQuery = '');
                },
              ),
            ),
            if (_actionError != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _actionError!,
                    style: TextStyle(color: scheme.error, fontSize: 12),
                  ),
                ),
              ),
            Expanded(
              child: AnimatedSwitcher(
                duration: reduced ? Duration.zero : MeowoMotion.enterFast,
                reverseDuration: reduced ? Duration.zero : MeowoMotion.exitFast,
                switchInCurve: MeowoMotion.standard,
                switchOutCurve: MeowoMotion.exit,
                child: roots.isEmpty && lowerQuery.isNotEmpty
                    ? KeyedSubtree(
                        key: const ValueKey('outline-no-match'),
                        child: _centeredState(
                          icon: Icons.search_off,
                          iconColor: scheme.outline,
                          title: l10n.searchNoResults,
                          body: '',
                        ),
                      )
                    : ListView.builder(
                        key: const ValueKey('outline-list'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        itemCount: roots.length,
                        itemBuilder: (context, index) => _buildNodeSubtree(
                          context,
                          entry: roots[index],
                          depth: 0,
                          lowerQuery: lowerQuery,
                          currentSource: currentSource,
                          sourceToDocIndex: sourceToDocIndex,
                          l10n: l10n,
                          scheme: scheme,
                          reduced: reduced,
                        ),
                      ),
              ),
            ),
            if (controller.meta.isBook &&
                !controller.readOnly &&
                widget.onSynthesizeMindmap != null &&
                info.outline.isNotEmpty)
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
                  child: FilledButton.tonalIcon(
                    key: const ValueKey('outline-synthesize-mindmap'),
                    onPressed: _synthesizing
                        ? null
                        : () async {
                            setState(() => _synthesizing = true);
                            try {
                              final excerpts =
                                  await collectBookMindmapExcerpts(controller);
                              if (!context.mounted ||
                                  !mounted ||
                                  controller.isDisposed) {
                                return;
                              }
                              final count = countMindmapOutlineNodes(
                                info.outline,
                              );
                              final populatedOnly = await showMeowoDialog<bool>(
                                context: context,
                                builder: (_) => _SynthesizeMindmapDialog(
                                  chapterCount: count,
                                  excerptCount: excerpts.length,
                                  initialPopulatedOnly:
                                      excerpts.isNotEmpty && count > 0,
                                ),
                              );
                              if (populatedOnly == null ||
                                  !mounted ||
                                  controller.isDisposed) {
                                return;
                              }
                              await widget.onSynthesizeMindmap!(
                                excerpts: excerpts,
                                populatedChaptersOnly: populatedOnly,
                              );
                            } finally {
                              if (mounted) {
                                setState(() => _synthesizing = false);
                              }
                            }
                          },
                    icon: const Icon(Icons.account_tree_outlined, size: 17),
                    label: Text(
                      l10n.synthesizeMindmap,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
                    ],
                  );
                },
              );
    if (widget.embedded) {
      return body;
    }
    return SafeArea(
      top: false,
      child: SizedBox(
        key: const ValueKey('outline-sheet'),
        height: _sheetHeight(context, fraction: 0.84),
        child: Column(
          children: [
            _sheetHeader(context, icon: Icons.toc, title: l10n.readerOutline),
            const Divider(height: 1),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
