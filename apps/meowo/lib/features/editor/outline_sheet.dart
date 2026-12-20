part of 'reader_sheets.dart';

// Outline / table of contents
// ---------------------------------------------------------------------------

class OutlineSheet extends StatefulWidget {
  const OutlineSheet({super.key, required this.controller});

  final EditorController controller;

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
  String? _actionError;

  EditorController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    unawaited(controller.loadReaderInfo());
  }

  List<_OutlineRow> _flatten(
    List<BookOutlineNode> nodes, {
    String prefix = '',
    int depth = 0,
  }) {
    final rows = <_OutlineRow>[];
    for (var i = 0; i < nodes.length; i++) {
      final node = nodes[i];
      final path = '$prefix$i';
      final hasChildren = node.children.isNotEmpty;
      final expanded = _expanded.contains(path);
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
        rows.addAll(_flatten(node.children, prefix: '$path/', depth: depth + 1));
      }
    }
    return rows;
  }

  Future<void> _activate(BookOutlineNode node) async {
    setState(() => _actionError = null);
    if (node.pageIndex != null) {
      final navigated = await controller.goToSourcePage(node.pageIndex!);
      if (!mounted) return;
      if (navigated) {
        Navigator.of(context).pop();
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
    return SafeArea(
      top: false,
      child: SizedBox(
        key: const ValueKey('outline-sheet'),
        height: _sheetHeight(context, fraction: 0.84),
        child: Column(
          children: [
            _sheetHeader(
              context,
              icon: Icons.toc,
              title: l10n.readerOutline,
            ),
            const Divider(height: 1),
            Expanded(
              child: ListenableBuilder(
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
                        onPressed: () => unawaited(controller.loadReaderInfo(refresh: true)),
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
                  final rows = _flatten(info.outline);
                  final currentSource = controller.currentSourceIndex;
                  return Column(
                    children: [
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
                        child: ListView.builder(
                          key: const ValueKey('outline-list'),
                          itemCount: rows.length,
                          itemBuilder: (context, index) {
                            final row = rows[index];
                            final node = row.node;
                            final selected =
                                node.pageIndex != null && node.pageIndex == currentSource;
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
                            return Material(
                              color: selected
                                  ? scheme.secondaryContainer.withValues(alpha: 0.6)
                                  : Colors.transparent,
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
                                    start: 8 + math.min(row.depth, 6) * 16,
                                    end: 12,
                                    top: 2,
                                    bottom: 2,
                                  ),
                                  child: Row(
                                    children: [
                                      if (row.hasChildren)
                                        IconButton(
                                          key: ValueKey('outline-toggle-${row.path}'),
                                          onPressed: () {
                                            setState(() {
                                              if (!_expanded.add(row.path)) {
                                                _expanded.remove(row.path);
                                              }
                                            });
                                          },
                                          icon: Icon(
                                            row.expanded
                                                ? Icons.expand_more
                                                : Icons.chevron_right,
                                            size: 20,
                                          ),
                                        )
                                      else
                                        const SizedBox(width: 40),
                                      Expanded(
                                        child: Semantics(
                                          button: true,
                                          selected: selected,
                                          label: title,
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(vertical: 12),
                                            child: Text(
                                              title,
                                              maxLines: 3,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontWeight: selected
                                                    ? FontWeight.w600
                                                    : FontWeight.w400,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (docIndex >= 0)
                                        Padding(
                                          padding: const EdgeInsets.only(left: 8),
                                          child: ConstrainedBox(
                                            constraints: const BoxConstraints(
                                              maxWidth: 120,
                                            ),
                                            child: Text(
                                              controller.pageLabelOrNumber(docIndex),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: scheme.onSurfaceVariant,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      if (node.pageIndex == null && node.uri.isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.only(left: 6),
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
                            );
                          },
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
