import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/anchored_menu.dart';
import '../../ui/confirm_dialog.dart';
import '../../ui/error_feedback.dart';
import '../../ui/controls.dart';
import '../../ui/home_chrome.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import 'outline_controller.dart';
import 'outline_menus.dart';

class OutlineSidebar extends StatefulWidget {
  const OutlineSidebar({
    super.key,
    required this.controller,
    required this.onSelectPage,
    required this.onCreatePage,
  });

  final OutlineController controller;
  final ValueChanged<String> onSelectPage;
  final void Function({String? parentId}) onCreatePage;

  @override
  State<OutlineSidebar> createState() => _OutlineSidebarState();
}

class _OutlineSidebarState extends State<OutlineSidebar> {
  final Set<String> _expandedIds = {};
  List<OutlinePageSummary>? _branchSource;
  Map<String, OutlinePageSummary> _branchById = const {};
  bool _showArchived = false;
  bool _showTrash = false;
  String? _lastActivePageId;
  String? _draggingPageId;
  late final TextEditingController _searchCtrl =
      TextEditingController(text: widget.controller.sidebarSearchQuery);

  @override
  void initState() {
    super.initState();
    _ensureActiveExpandedIfChanged();
  }

  @override
  void didUpdateWidget(covariant OutlineSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      _searchCtrl.text = widget.controller.sidebarSearchQuery;
      _expandedIds.clear();
      _branchSource = null;
      _branchById = const {};
      _lastActivePageId = null;
      _draggingPageId = null;
    }
    _ensureActiveExpandedIfChanged();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _ensureActiveExpandedIfChanged() {
    final activeId = widget.controller.activePage?.id;
    if (activeId == null || activeId == _lastActivePageId) return;
    _lastActivePageId = activeId;
    for (final a in outlineAncestors(widget.controller.allPages, activeId)) {
      if (a.id != activeId) _expandedIds.add(a.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    _ensureActiveExpandedIfChanged();
    final ctrl = widget.controller;
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final searching = ctrl.sidebarSearchQuery.trim().isNotEmpty;

    final draggingNested =
        !ctrl.readOnly &&
        !searching &&
        _draggingPageId != null &&
        _branchLookup()[_draggingPageId!]?.parentId != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: MeowoPillSearchField(
                  controller: _searchCtrl,
                  hintText: l10n.outlineSearchPagesHint,
                  clearTooltip: l10n.searchClear,
                  fillColor: MeowoSurface.blockColor(scheme),
                  height: MeowoControl.compactHeight,
                  fontSize: MeowoType.label,
                  onChanged: ctrl.setSidebarSearchQuery,
                  onClear: () {
                    _searchCtrl.clear();
                    ctrl.setSidebarSearchQuery('');
                  },
                ),
              ),
              if (!ctrl.readOnly) ...[
                const SizedBox(width: 4),
                IconButton(
                  iconSize: MeowoIconSize.md,
                  tooltip: l10n.outlineNewPage,
                  padding: EdgeInsets.zero,
                  constraints: MeowoControl.toolbarIconConstraints,
                  icon: const Icon(Icons.add_rounded),
                  onPressed: () => widget.onCreatePage(),
                ),
              ],
            ],
          ),
        ),
        MeowoReveal(
          visible: draggingNested,
          slideOffset: const Offset(0, -0.2),
          alignment: Alignment.topCenter,
          enterDuration: MeowoMotion.enterFast,
          exitDuration: MeowoMotion.exitFast,
          child: draggingNested
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                  child: _buildPinnedRootDropBar(context, l10n),
                )
              : const SizedBox.shrink(),
        ),
        Expanded(
          child: searching
              ? _buildSearchResults(context, ctrl, l10n)
              : ListView(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
                  children: [
                    if (ctrl.pinnedPages.isNotEmpty) ...[
                      _sectionLabel(context, l10n.outlineSectionPinned),
                      for (final p in ctrl.pinnedPages)
                        _simpleRow(context, p, Icons.push_pin_rounded, l10n),
                      const SizedBox(height: 8),
                    ],
                    _buildRootDropHeader(context, ctrl, l10n),
                    for (final node in ctrl.activeTree)
                      ..._buildTreeRows(context, node, l10n),
                    if (!ctrl.readOnly) ...[
                      const SizedBox(height: 4),
                      _buildRootDropFooter(context, ctrl, l10n),
                    ],
                    if (ctrl.archivedPages.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      _collapsibleSection(
                        context,
                        l10n.outlineSectionArchived(ctrl.archivedPages.length),
                        _showArchived,
                        () => setState(() => _showArchived = !_showArchived),
                      ),
                      MeowoReveal(
                        visible: _showArchived,
                        slideOffset: const Offset(0, -0.05),
                        alignment: Alignment.topCenter,
                        enterDuration: MeowoMotion.enterFast,
                        exitDuration: MeowoMotion.exitFast,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final a in ctrl.archivedPages)
                              ListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                leading: const Icon(
                                  Icons.archive_outlined,
                                  size: MeowoIconSize.xs,
                                ),
                                title: Text(
                                  a.title.isEmpty ? l10n.untitled : a.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: MeowoType.labelStyle(scheme.onSurface),
                                ),
                                trailing: ctrl.readOnly
                                    ? null
                                    : IconButton(
                                        iconSize: MeowoIconSize.xs,
                                        tooltip: l10n.outlineUnarchive,
                                        icon: const Icon(
                                          Icons.unarchive_outlined,
                                        ),
                                        onPressed: () => ctrl.archivePage(
                                          a.id,
                                          archived: false,
                                        ),
                                      ),
                                onTap: () => widget.onSelectPage(a.id),
                              ),
                          ],
                        ),
                      ),
                    ],
                    if (ctrl.trashedPages.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      _collapsibleSection(
                        context,
                        l10n.outlineSectionTrash(ctrl.trashedPages.length),
                        _showTrash,
                        () => setState(() => _showTrash = !_showTrash),
                      ),
                      MeowoReveal(
                        visible: _showTrash,
                        slideOffset: const Offset(0, -0.05),
                        alignment: Alignment.topCenter,
                        enterDuration: MeowoMotion.enterFast,
                        exitDuration: MeowoMotion.exitFast,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final tr in ctrl.trashedPages)
                              ListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                leading: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: MeowoIconSize.xs,
                                ),
                                title: Text(
                                  tr.title.isEmpty ? l10n.untitled : tr.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: MeowoType.labelStyle(scheme.onSurface),
                                ),
                                trailing: ctrl.readOnly
                                    ? null
                                    : Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          IconButton(
                                            iconSize: MeowoIconSize.xs,
                                            tooltip: l10n.restore,
                                            icon: const Icon(
                                              Icons.restore_from_trash_rounded,
                                            ),
                                            onPressed: () =>
                                                ctrl.restorePage(tr.id),
                                          ),
                                          IconButton(
                                            iconSize: MeowoIconSize.xs,
                                            tooltip:
                                                l10n.outlineDeletePermanently,
                                            icon: Icon(
                                              Icons.delete_forever_outlined,
                                              color: scheme.error,
                                            ),
                                            onPressed: () async {
                                              final ok =
                                                  await showConfirmDialog(
                                                    context,
                                                    title: l10n
                                                        .outlineDeletePermanentlyTitle,
                                                    content: Text(
                                                      l10n
                                                          .outlineDeletePermanentlyBody,
                                                    ),
                                                    confirmLabel: l10n
                                                        .outlineDeletePermanently,
                                                    destructive: true,
                                                  );
                                              if (ok) {
                                                await ctrl.purgePage(tr.id);
                                              }
                                            },
                                          ),
                                        ],
                                      ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildSearchResults(
    BuildContext context,
    OutlineController ctrl,
    AppLocalizations l10n,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final hits = ctrl.sidebarSearchHits;
    if (hits.isEmpty) {
      return Center(
        child: Text(
          l10n.outlineNoMatches,
          style: MeowoType.labelStyle(scheme.onSurfaceVariant),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      itemCount: hits.length,
      itemBuilder: (context, i) {
        final h = hits[i];
        return ListTile(
          dense: true,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MeowoRadius.xs),
          ),
          leading: Text(
            h.icon.isEmpty ? '📄' : h.icon,
            style: const TextStyle(fontSize: 15),
          ),
          title: Text(
            h.title.isEmpty ? l10n.untitled : h.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MeowoType.labelStyle(
              scheme.onSurface,
              weight: FontWeight.w500,
            ),
          ),
          subtitle: h.match.isEmpty && h.before.isEmpty
              ? null
              : Text.rich(
                  TextSpan(
                    style: MeowoType.captionStyle(scheme.onSurfaceVariant),
                    children: [
                      TextSpan(text: h.before),
                      if (h.match.isNotEmpty)
                        TextSpan(
                          text: h.match,
                          style: TextStyle(
                            backgroundColor: scheme.primaryContainer,
                            color: scheme.onPrimaryContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      TextSpan(text: h.after),
                    ],
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
          onTap: () => widget.onSelectPage(h.pageId),
        );
      },
    );
  }

  Widget _buildPinnedRootDropBar(
    BuildContext context,
    AppLocalizations l10n,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return DragTarget<String>(
      key: const ValueKey('outline-pinned-root-drop-zone'),
      onWillAcceptWithDetails: (details) =>
          _branchLookup()[details.data]?.parentId != null,
      onAcceptWithDetails: (details) {
        if (_draggingPageId != null) {
          setState(() => _draggingPageId = null);
        }
        unawaited(_movePageFromDrop(details.data, null));
      },
      builder: (context, candidates, _) {
        final active = candidates.isNotEmpty;
        return AnimatedContainer(
          duration: MeowoMotion.reduce(context)
              ? Duration.zero
              : MeowoMotion.enterFast,
          constraints: const BoxConstraints(minHeight: 46),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: active
                ? scheme.primary.withValues(alpha: 0.22)
                : scheme.primaryContainer.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(MeowoRadius.sm),
            border: Border.all(
              color: active
                  ? scheme.primary
                  : scheme.primary.withValues(alpha: 0.55),
              width: active ? 2 : 1.25,
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.drive_file_move_outlined,
                size: MeowoIconSize.sm,
                color: scheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.outlineDropToRoot,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeowoType.labelStyle(
                    scheme.primary,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildRootDropHeader(
    BuildContext context,
    OutlineController ctrl,
    AppLocalizations l10n,
  ) {
    if (ctrl.readOnly) {
      return _sectionLabel(context, l10n.outlineSectionPages);
    }
    final scheme = Theme.of(context).colorScheme;
    return DragTarget<String>(
      key: const ValueKey('outline-root-drop-header'),
      onWillAcceptWithDetails: (details) =>
          _branchLookup()[details.data]?.parentId != null,
      onAcceptWithDetails: (details) {
        unawaited(_movePageFromDrop(details.data, null));
      },
      builder: (context, candidates, _) {
        final active = candidates.isNotEmpty;
        return AnimatedContainer(
          duration: MeowoMotion.reduce(context)
              ? Duration.zero
              : MeowoMotion.enterFast,
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
          decoration: BoxDecoration(
            color: active ? scheme.primary.withValues(alpha: 0.14) : null,
            borderRadius: BorderRadius.circular(MeowoRadius.xs),
            border: active
                ? Border.all(color: scheme.primary, width: 1.5)
                : null,
          ),
          child: Row(
            children: [
              Text(
                l10n.outlineSectionPages,
                style: MeowoType.captionStyle(
                  active ? scheme.primary : scheme.onSurfaceVariant,
                  weight: FontWeight.w600,
                ),
              ),
              if (active) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.outlineDropToRoot,
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeowoType.captionStyle(
                      scheme.primary,
                      weight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildRootDropFooter(
    BuildContext context,
    OutlineController ctrl,
    AppLocalizations l10n,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return DragTarget<String>(
      key: const ValueKey('outline-root-drop-zone'),
      onWillAcceptWithDetails: (details) =>
          _branchLookup()[details.data]?.parentId != null,
      onAcceptWithDetails: (details) {
        unawaited(_movePageFromDrop(details.data, null));
      },
      builder: (context, candidates, _) {
        final active = candidates.isNotEmpty;
        return AnimatedContainer(
          duration: MeowoMotion.reduce(context)
              ? Duration.zero
              : MeowoMotion.enterFast,
          decoration: BoxDecoration(
            color: active ? scheme.primary.withValues(alpha: 0.14) : null,
            borderRadius: BorderRadius.circular(MeowoRadius.xs),
            border: active
                ? Border.all(color: scheme.primary, width: 1.5)
                : null,
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(MeowoRadius.xs),
            onTap: () => widget.onCreatePage(),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                children: [
                  Icon(
                    active
                        ? Icons.drive_file_move_outlined
                        : Icons.add_rounded,
                    size: MeowoIconSize.xs,
                    color: active ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      active ? l10n.outlineDropToRoot : l10n.outlineNewPage,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeowoType.labelStyle(
                        active ? scheme.primary : scheme.onSurfaceVariant,
                        weight: active ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _sectionLabel(BuildContext context, String label) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
      child: Text(
        label,
        style: MeowoType.captionStyle(
          Theme.of(context).colorScheme.onSurfaceVariant,
          weight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _collapsibleSection(
    BuildContext context,
    String label,
    bool open,
    VoidCallback onTap,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(MeowoRadius.xs),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(
          children: [
            AnimatedRotation(
              turns: open ? 0.25 : 0.0,
              duration: MeowoMotion.reduce(context)
                  ? Duration.zero
                  : MeowoMotion.enterFast,
              child: Icon(
                Icons.chevron_right_rounded,
                size: MeowoIconSize.xs,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: MeowoType.captionStyle(
                scheme.onSurfaceVariant,
                weight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _simpleRow(
    BuildContext context,
    OutlinePageSummary p,
    IconData fallback,
    AppLocalizations l10n,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final active = widget.controller.activePage?.id == p.id;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 1),
      decoration: BoxDecoration(
        color: active ? scheme.primaryContainer.withValues(alpha: 0.55) : null,
        borderRadius: BorderRadius.circular(MeowoRadius.xs),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(MeowoRadius.xs),
        onTap: () => widget.onSelectPage(p.id),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            children: [
              p.icon.isNotEmpty
                  ? Text(p.icon, style: const TextStyle(fontSize: 14))
                  : Icon(
                      fallback,
                      size: MeowoIconSize.xs,
                      color: scheme.onSurfaceVariant,
                    ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  p.title.isEmpty ? l10n.untitled : p.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeowoType.labelStyle(
                    active ? scheme.onPrimaryContainer : scheme.onSurface,
                    weight: active ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildTreeRows(
    BuildContext context,
    OutlineTreeNode node,
    AppLocalizations l10n,
  ) {
    final ctrl = widget.controller;
    final p = node.page;
    final hasChildren = node.children.isNotEmpty;
    final expanded = _expandedIds.contains(p.id);
    final active = ctrl.activePage?.id == p.id;
    final scheme = Theme.of(context).colorScheme;

    Widget rowContent({bool highlightDrop = false}) => Container(
      margin: const EdgeInsets.symmetric(vertical: 1),
      padding: EdgeInsetsDirectional.only(
        start: (node.depth * 14.0).clamp(0.0, 84.0),
      ),
      decoration: BoxDecoration(
        color: highlightDrop
            ? scheme.primary.withValues(alpha: 0.16)
            : (active
                  ? scheme.primaryContainer.withValues(alpha: 0.55)
                  : null),
        borderRadius: BorderRadius.circular(MeowoRadius.xs),
        border: highlightDrop
            ? Border.all(color: scheme.primary, width: 1.5)
            : null,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(MeowoRadius.xs),
        onTap: () => widget.onSelectPage(p.id),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 2, 4),
          child: Row(
            children: [
              SizedBox(
                width: 28,
                height: 28,
                child: hasChildren
                    ? Tooltip(
                        message: expanded
                            ? l10n.outlineCollapse
                            : l10n.outlineExpand,
                        child: Semantics(
                          button: true,
                          label: expanded
                              ? l10n.outlineCollapse
                              : l10n.outlineExpand,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(MeowoRadius.xs),
                            onTap: () => setState(() {
                              if (!_expandedIds.remove(p.id)) {
                                _expandedIds.add(p.id);
                              }
                            }),
                            child: AnimatedRotation(
                              turns: expanded ? 0.25 : 0.0,
                              duration: MeowoMotion.reduce(context)
                                  ? Duration.zero
                                  : MeowoMotion.enterFast,
                              child: Icon(
                                Icons.chevron_right_rounded,
                                size: MeowoIconSize.xs,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      )
                    : null,
              ),
              p.icon.isNotEmpty
                  ? Padding(
                      padding: const EdgeInsetsDirectional.only(end: 6),
                      child: Text(p.icon, style: const TextStyle(fontSize: 14)),
                    )
                  : Padding(
                      padding: const EdgeInsetsDirectional.only(end: 6),
                      child: Icon(
                        Icons.description_outlined,
                        size: MeowoIconSize.xs,
                        color: active ? scheme.primary : scheme.onSurfaceVariant,
                      ),
                    ),
              Expanded(
                child: Text(
                  p.title.isEmpty ? l10n.untitled : p.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeowoType.labelStyle(
                    active ? scheme.onPrimaryContainer : scheme.onSurface,
                    weight: active ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              if (!ctrl.readOnly) ...[
                Tooltip(
                  message: l10n.outlineNewSubPage,
                  child: Semantics(
                    button: true,
                    label: l10n.outlineNewSubPage,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(MeowoRadius.xs),
                      onTap: () {
                        _expandedIds.add(p.id);
                        widget.onCreatePage(parentId: p.id);
                      },
                      child: SizedBox(
                        width: 28,
                        height: 28,
                        child: Icon(
                          Icons.add_rounded,
                          size: MeowoIconSize.xs,
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
                        ),
                      ),
                    ),
                  ),
                ),
                MeowoAnchoredMenuButton<String>(
                  padding: EdgeInsets.zero,
                  iconSize: MeowoIconSize.xs,
                  tooltip: l10n.more,
                  iconConstraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  icon: Icon(
                    Icons.more_horiz_rounded,
                    size: MeowoIconSize.xs,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
                  ),
                  onSelected: (action) => _handlePageAction(p, action, l10n),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'child',
                      child: MeowoMenuRow(
                        icon: Icons.add_rounded,
                        label: l10n.outlineNewSubPage,
                      ),
                    ),
                    PopupMenuItem(
                      value: 'pin',
                      child: MeowoMenuRow(
                        icon: p.pinned
                            ? Icons.push_pin_rounded
                            : Icons.push_pin_outlined,
                        label: p.pinned
                            ? l10n.outlineUnpinPage
                            : l10n.outlinePinPage,
                      ),
                    ),
                    PopupMenuItem(
                      value: 'icon',
                      child: MeowoMenuRow(
                        icon: Icons.sentiment_satisfied_alt_outlined,
                        label: l10n.outlineChangeIcon,
                      ),
                    ),
                    PopupMenuItem(
                      value: 'move',
                      child: MeowoMenuRow(
                        icon: Icons.drive_file_move_outlined,
                        label: l10n.outlineMoveTo,
                      ),
                    ),
                    PopupMenuItem(
                      value: 'dup',
                      child: MeowoMenuRow(
                        icon: Icons.content_copy_rounded,
                        label: l10n.outlineDuplicatePage,
                      ),
                    ),
                    PopupMenuItem(
                      value: 'archive',
                      child: MeowoMenuRow(
                        icon: Icons.archive_outlined,
                        label: l10n.outlineArchive,
                      ),
                    ),
                    const PopupMenuDivider(),
                    PopupMenuItem(
                      value: 'trash',
                      child: MeowoMenuRow(
                        icon: Icons.delete_outline_rounded,
                        label: l10n.moveToTrash,
                        destructive: true,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );

    Widget interactiveRow = rowContent();
    if (!ctrl.readOnly) {
      interactiveRow = DragTarget<String>(
        onWillAcceptWithDetails: (details) =>
            details.data != p.id && !_branchContains(p.id, details.data),
        onAcceptWithDetails: (details) {
          _expandedIds.add(p.id);
          unawaited(_movePageFromDrop(details.data, p.id));
        },
        builder: (context, candidates, _) {
          return LongPressDraggable<String>(
            data: p.id,
            onDragStarted: () {
              if (mounted && _draggingPageId != p.id) {
                setState(() => _draggingPageId = p.id);
              }
            },
            onDragEnd: (_) {
              if (mounted && _draggingPageId == p.id) {
                setState(() => _draggingPageId = null);
              }
            },
            onDraggableCanceled: (_, _) {
              if (mounted && _draggingPageId == p.id) {
                setState(() => _draggingPageId = null);
              }
            },
            feedback: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: MeowoSurface.floatingColor(scheme),
                borderRadius: BorderRadius.circular(MeowoRadius.xs),
                border: MeowoSurface.hairlineBorder(context, strong: true),
                boxShadow: MeowoSurface.elevatedShadows(
                  context,
                  floating: true,
                ),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: Text(
                  '${p.icon.isEmpty ? '📄' : p.icon} ${p.title.isEmpty ? l10n.untitled : p.title}',
                  style: MeowoType.labelStyle(scheme.onSurface),
                ),
              ),
            ),
            child: rowContent(highlightDrop: candidates.isNotEmpty),
          );
        },
      );
    }

    return [
      interactiveRow,
      if (hasChildren && expanded)
        for (final child in node.children) ..._buildTreeRows(context, child, l10n),
    ];
  }

  Map<String, OutlinePageSummary> _branchLookup() {
    final pages = widget.controller.allPages;
    if (!identical(pages, _branchSource)) {
      _branchSource = pages;
      _branchById = {for (final page in pages) page.id: page};
    }
    return _branchById;
  }

  bool _branchContains(String pageId, String ancestorId) {
    final byId = _branchLookup();
    String? current = pageId;
    var guard = 0;
    while (current != null && guard++ < 1024) {
      if (current == ancestorId) return true;
      current = byId[current]?.parentId;
    }
    return false;
  }

  Future<void> _movePageFromDrop(String pageId, String? parentId) async {
    try {
      final moved = await widget.controller.movePage(
        pageId,
        newParentId: parentId,
      );
      if (!moved && mounted) {
        showPlainSnackBar(context, context.l10n.errorGeneric);
      }
    } catch (error) {
      if (mounted) showPlainErrorSnackBar(context, error);
    }
  }

  Future<void> _handlePageAction(
    OutlinePageSummary p,
    String action,
    AppLocalizations l10n,
  ) async {
    final ctrl = widget.controller;
    try {
      switch (action) {
        case 'child':
          _expandedIds.add(p.id);
          widget.onCreatePage(parentId: p.id);
        case 'pin':
          await ctrl.togglePinPage(p.id);
        case 'icon':
          final icon = await showOutlineEmojiPicker(context);
          if (icon != null) await ctrl.setPageIcon(p.id, icon);
        case 'move':
          final picked = await showOutlineMoveParentPicker(
            context,
            pages: ctrl.activePages,
            movingPageId: p.id,
          );
          if (picked != null) {
            final moved = await ctrl.movePage(
              p.id,
              newParentId: picked.parentId,
            );
            if (!moved && mounted) {
              showPlainSnackBar(context, l10n.errorGeneric);
            }
          }
        case 'dup':
          await ctrl.duplicatePage(p.id);
        case 'archive':
          await ctrl.archivePage(p.id, archived: true);
        case 'trash':
          final ok = await showConfirmDialog(
            context,
            title: l10n.outlineMoveToTrashTitle,
            content: Text(l10n.outlineMoveToTrashBody),
            confirmLabel: l10n.moveToTrash,
            destructive: true,
          );
          if (ok) await ctrl.trashPage(p.id);
      }
    } catch (error) {
      if (mounted) showPlainErrorSnackBar(context, error);
    }
  }
}
