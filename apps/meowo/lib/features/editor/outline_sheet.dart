part of 'reader_sheets.dart';

// Outline / table of contents
// ---------------------------------------------------------------------------

class OutlineSheet extends StatefulWidget {
  const OutlineSheet({
    super.key,
    required this.controller,
    this.embedded = false,
    this.keepOpenOnNavigate = false,
  });

  final EditorController controller;
  final bool embedded;
  final bool keepOpenOnNavigate;

  @override
  State<OutlineSheet> createState() => _OutlineSheetState();
}

class _OutlineRow {
  const _OutlineRow({
    required this.path,
    required this.node,
    required this.depth,
    required this.hasChildren,
    required this.expanded,
  });

  final String path;
  final BookOutlineNode node;
  final int depth;
  final bool hasChildren;
  final bool expanded;
}

class _OutlineSheetState extends State<OutlineSheet> {
  final Set<String> _expanded = {};
  final TextEditingController _filterController = TextEditingController();
  String _filterQuery = '';
  String? _actionError;

  EditorController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    unawaited(controller.loadReaderInfo());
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

  List<_OutlineRow> _flatten(
    List<BookOutlineNode> nodes, {
    String prefix = '',
    int depth = 0,
    String lowerQuery = '',
  }) {
    final rows = <_OutlineRow>[];
    final filtering = lowerQuery.isNotEmpty;
    for (var i = 0; i < nodes.length; i++) {
      final node = nodes[i];
      if (filtering && !_nodeOrDescendantMatches(node, lowerQuery)) continue;
      final path = '$prefix$i';
      final hasChildren = node.children.isNotEmpty;
      final expanded = filtering ? hasChildren : _expanded.contains(path);
      rows.add(
        _OutlineRow(
          path: path,
          node: node,
          depth: depth,
          hasChildren: hasChildren,
          expanded: expanded,
        ),
      );
      if (hasChildren && expanded) {
        rows.addAll(
          _flatten(
            node.children,
            prefix: '$path/',
            depth: depth + 1,
            lowerQuery: lowerQuery,
          ),
        );
      }
    }
    return rows;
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
        if (!widget.keepOpenOnNavigate) {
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
        final rows = _flatten(info.outline, lowerQuery: lowerQuery);
        final currentSource = controller.currentSourceIndex;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: TextField(
                key: const ValueKey('outline-filter-field'),
                controller: _filterController,
                textInputAction: TextInputAction.search,
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: scheme.surfaceContainerLow,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(
                      color: scheme.outlineVariant.withValues(alpha: 0.55),
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(
                      color: scheme.outlineVariant.withValues(alpha: 0.5),
                    ),
                  ),
                  prefixIcon: const Icon(Icons.search, size: 17),
                  hintText: l10n.outlineFilterHint,
                  suffixIcon: AnimatedSwitcher(
                    duration: MeowoMotion.reduce(context)
                        ? Duration.zero
                        : MeowoMotion.exitFast,
                    child: _filterQuery.isEmpty
                        ? const SizedBox.shrink(
                            key: ValueKey('outline-filter-empty'),
                          )
                        : IconButton(
                            key: const ValueKey('outline-filter-clear'),
                            tooltip: l10n.searchClear,
                            onPressed: () {
                              _filterController.clear();
                              setState(() => _filterQuery = '');
                            },
                            icon: const Icon(Icons.clear, size: 17),
                          ),
                  ),
                ),
                onChanged: (value) {
                  setState(() => _filterQuery = value);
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
                duration: MeowoMotion.reduce(context)
                    ? Duration.zero
                    : MeowoMotion.enterFast,
                reverseDuration: MeowoMotion.reduce(context)
                    ? Duration.zero
                    : MeowoMotion.exitFast,
                switchInCurve: MeowoMotion.standard,
                switchOutCurve: MeowoMotion.exit,
                child: rows.isEmpty && lowerQuery.isNotEmpty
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
                        itemCount: rows.length,
                        itemBuilder: (context, index) {
                          final row = rows[index];
                          final node = row.node;
                          final selected =
                              node.pageIndex != null &&
                              node.pageIndex == currentSource;
                          final title = node.title.trim().isEmpty
                              ? l10n.untitled
                              : node.title;
                          final docIndex = node.pageIndex == null
                              ? -1
                              : controller.pages.indexWhere(
                                  (page) =>
                                      !page.isNotePage &&
                                      page.sourceIndex == node.pageIndex,
                                );
                          final reduced = MeowoMotion.reduce(context);
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 1),
                            child: AnimatedContainer(
                              duration: reduced
                                  ? Duration.zero
                                  : MeowoMotion.enterFast,
                              curve: MeowoMotion.standard,
                              decoration: BoxDecoration(
                                color: selected
                                    ? scheme.primaryContainer.withValues(
                                        alpha: 0.55,
                                      )
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Material(
                                type: MaterialType.transparency,
                                borderRadius: BorderRadius.circular(10),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  key: ValueKey('outline-node-${row.path}'),
                                  onTap: () {
                                    if (node.pageIndex == null &&
                                        node.uri.isEmpty &&
                                        row.hasChildren) {
                                      setState(() {
                                        if (!_expanded.add(row.path)) {
                                          _expanded.remove(row.path);
                                        }
                                      });
                                    } else {
                                      unawaited(_activate(node));
                                    }
                                  },
                                  child: Padding(
                                    padding: EdgeInsetsDirectional.only(
                                      start: 4 + math.min(row.depth, 6) * 16,
                                      end: 10,
                                      top: 2,
                                      bottom: 2,
                                    ),
                                    child: Row(
                                      children: [
                                        if (row.hasChildren)
                                          IconButton(
                                            key: ValueKey(
                                              'outline-toggle-${row.path}',
                                            ),
                                            visualDensity:
                                                VisualDensity.compact,
                                            onPressed: () {
                                              setState(() {
                                                if (!_expanded.add(row.path)) {
                                                  _expanded.remove(row.path);
                                                }
                                              });
                                            },
                                            icon: AnimatedRotation(
                                              turns: row.expanded ? 0.25 : 0.0,
                                              duration: reduced
                                                  ? Duration.zero
                                                  : MeowoMotion.enterFast,
                                              curve: MeowoMotion.standard,
                                              child: const Icon(
                                                Icons.chevron_right,
                                                size: 20,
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
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    vertical: 10,
                                                  ),
                                              child: Text(
                                                title,
                                                maxLines: 3,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontWeight: selected
                                                      ? FontWeight.w600
                                                      : FontWeight.w400,
                                                  color: selected
                                                      ? scheme
                                                            .onPrimaryContainer
                                                      : scheme.onSurface,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                        if (docIndex >= 0)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              left: 8,
                                            ),
                                            child: ConstrainedBox(
                                              constraints: const BoxConstraints(
                                                maxWidth: 120,
                                              ),
                                              child: Text(
                                                controller.pageLabelOrNumber(
                                                  docIndex,
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: selected
                                                      ? FontWeight.w600
                                                      : FontWeight.w400,
                                                  color: selected
                                                      ? scheme.primary
                                                      : scheme.onSurfaceVariant,
                                                  fontFeatures: const [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        if (node.pageIndex == null &&
                                            node.uri.isNotEmpty)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              left: 6,
                                            ),
                                            child: Icon(
                                              Icons.open_in_new,
                                              size: 15,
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
                        },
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
