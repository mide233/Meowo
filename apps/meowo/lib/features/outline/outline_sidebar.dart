import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../ui/confirm_dialog.dart';
import 'outline_controller.dart';
import 'outline_menus.dart';

class OutlineSidebar extends StatefulWidget {
  const OutlineSidebar({
    super.key,
    required this.controller,
    required this.zh,
    required this.onSelectPage,
    required this.onCreatePage,
    this.onCloseMobile,
  });

  final OutlineController controller;
  final bool zh;
  final ValueChanged<String> onSelectPage;
  final void Function({String? parentId}) onCreatePage;
  final VoidCallback? onCloseMobile;

  @override
  State<OutlineSidebar> createState() => _OutlineSidebarState();
}

class _OutlineSidebarState extends State<OutlineSidebar> {
  final Set<String> _expandedIds = {};
  bool _showTemplates = false;
  bool _showArchived = false;
  bool _showTrash = false;
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _ensureActiveExpanded() {
    final active = widget.controller.activePage;
    if (active == null) return;
    for (final a in outlineAncestors(widget.controller.allPages, active.id)) {
      if (a.id != active.id) _expandedIds.add(a.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    _ensureActiveExpanded();
    final ctrl = widget.controller;
    final scheme = Theme.of(context).colorScheme;
    final zh = widget.zh;
    final searching = ctrl.sidebarSearchQuery.trim().isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  style: const TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: zh ? '搜索页面...' : 'Search pages...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 17),
                    suffixIcon: searching
                        ? IconButton(
                            iconSize: 16,
                            icon: const Icon(Icons.clear_rounded),
                            onPressed: () {
                              _searchCtrl.clear();
                              ctrl.setSidebarSearchQuery('');
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: scheme.primary.withValues(alpha: 0.45)),
                    ),
                  ),
                  onChanged: ctrl.setSidebarSearchQuery,
                ),
              ),
              if (!ctrl.readOnly) ...[
                const SizedBox(width: 4),
                IconButton(
                  iconSize: 20,
                  tooltip: zh ? '新建页面' : 'New page',
                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                  icon: const Icon(Icons.add_rounded),
                  onPressed: () => widget.onCreatePage(),
                ),
              ],
            ],
          ),
        ),
          Expanded(
            child: searching
                ? _buildSearchResults(context, ctrl)
                : ListView(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
                    children: [
                      if (ctrl.pinnedPages.isNotEmpty) ...[
                        _sectionLabel(context, zh ? '已置顶' : 'Pinned'),
                        for (final p in ctrl.pinnedPages)
                          _simpleRow(context, p, Icons.push_pin_rounded),
                        const SizedBox(height: 8),
                      ],
                      _sectionLabel(context, zh ? '文档树' : 'Documents'),
                      for (final node in ctrl.activeTree)
                        ..._buildTreeRows(context, node),
                      if (!ctrl.readOnly) ...[
                        const SizedBox(height: 4),
                        InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => widget.onCreatePage(),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.add_rounded,
                                  size: 16,
                                  color: scheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  zh ? '新建页面' : 'New page',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                      if (ctrl.templatePages.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        _collapsibleSection(
                          context,
                          zh ? '模板 (${ctrl.templatePages.length})' : 'Templates (${ctrl.templatePages.length})',
                          _showTemplates,
                          () => setState(() => _showTemplates = !_showTemplates),
                        ),
                        if (_showTemplates)
                          for (final t in ctrl.templatePages)
                            ListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                              leading: Text(
                                t.icon.isEmpty ? '📋' : t.icon,
                                style: const TextStyle(fontSize: 15),
                              ),
                              title: Text(
                                t.title.isEmpty ? (zh ? '无标题模板' : 'Untitled') : t.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13),
                              ),
                              trailing: ctrl.readOnly
                                  ? null
                                  : IconButton(
                                      iconSize: 16,
                                      tooltip: zh ? '使用模板' : 'Use template',
                                      icon: const Icon(Icons.play_arrow_rounded),
                                      onPressed: () async {
                                        final p = await ctrl.instantiatePageTemplate(t.id);
                                        if (p != null) widget.onSelectPage(p.id);
                                      },
                                    ),
                              onTap: () => widget.onSelectPage(t.id),
                            ),
                      ],
                      if (ctrl.archivedPages.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        _collapsibleSection(
                          context,
                          zh ? '已归档 (${ctrl.archivedPages.length})' : 'Archived (${ctrl.archivedPages.length})',
                          _showArchived,
                          () => setState(() => _showArchived = !_showArchived),
                        ),
                        if (_showArchived)
                          for (final a in ctrl.archivedPages)
                            ListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                              leading: const Icon(Icons.archive_outlined, size: 16),
                              title: Text(
                                a.title.isEmpty ? (zh ? '无标题' : 'Untitled') : a.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13),
                              ),
                              trailing: ctrl.readOnly
                                  ? null
                                  : IconButton(
                                      iconSize: 16,
                                      tooltip: zh ? '取消归档' : 'Unarchive',
                                      icon: const Icon(Icons.unarchive_outlined),
                                      onPressed: () => ctrl.archivePage(a.id, archived: false),
                                    ),
                              onTap: () => widget.onSelectPage(a.id),
                            ),
                      ],
                      if (ctrl.trashedPages.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        _collapsibleSection(
                          context,
                          zh ? '回收站 (${ctrl.trashedPages.length})' : 'Trash (${ctrl.trashedPages.length})',
                          _showTrash,
                          () => setState(() => _showTrash = !_showTrash),
                        ),
                        if (_showTrash)
                          for (final tr in ctrl.trashedPages)
                            ListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                              leading: const Icon(Icons.delete_outline_rounded, size: 16),
                              title: Text(
                                tr.title.isEmpty ? (zh ? '无标题' : 'Untitled') : tr.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13),
                              ),
                              trailing: ctrl.readOnly
                                  ? null
                                  : Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          iconSize: 16,
                                          tooltip: zh ? '恢复' : 'Restore',
                                          icon: const Icon(Icons.restore_from_trash_rounded),
                                          onPressed: () => ctrl.restorePage(tr.id),
                                        ),
                                        IconButton(
                                          iconSize: 16,
                                          tooltip: zh ? '永久删除' : 'Delete permanently',
                                          icon: Icon(
                                            Icons.delete_forever_outlined,
                                            color: scheme.error,
                                          ),
                                          onPressed: () async {
                                            final ok = await showConfirmDialog(
                                              context,
                                              title: zh ? '永久删除？' : 'Delete permanently?',
                                              content: Text(
                                                zh
                                                    ? '此操作不可撤销，该页面及其子页面将被永久删除。'
                                                    : 'This cannot be undone. This page and its sub-pages will be permanently deleted.',
                                              ),
                                              confirmLabel: zh ? '永久删除' : 'Delete',
                                              destructive: true,
                                            );
                                            if (ok) await ctrl.purgePage(tr.id);
                                          },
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

  Widget _buildSearchResults(BuildContext context, OutlineController ctrl) {
    final scheme = Theme.of(context).colorScheme;
    final hits = ctrl.sidebarSearchHits;
    if (hits.isEmpty) {
      return Center(
        child: Text(
          widget.zh ? '无匹配页面' : 'No matching pages',
          style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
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
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          leading: Text(
            h.icon.isEmpty ? '📄' : h.icon,
            style: const TextStyle(fontSize: 15),
          ),
          title: Text(
            h.title.isEmpty ? (widget.zh ? '无标题' : 'Untitled') : h.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
          ),
          subtitle: h.match.isEmpty && h.before.isEmpty
              ? null
              : Text.rich(
                  TextSpan(
                    style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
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

  Widget _sectionLabel(BuildContext context, String label) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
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
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(
          children: [
            Icon(
              open ? Icons.expand_more_rounded : Icons.chevron_right_rounded,
              size: 16,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _simpleRow(BuildContext context, OutlinePageSummary p, IconData fallback) {
    final scheme = Theme.of(context).colorScheme;
    final active = widget.controller.activePage?.id == p.id;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 1),
      decoration: BoxDecoration(
        color: active ? scheme.primaryContainer.withValues(alpha: 0.55) : null,
        borderRadius: BorderRadius.circular(8),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => widget.onSelectPage(p.id),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            children: [
              p.icon.isNotEmpty
                  ? Text(p.icon, style: const TextStyle(fontSize: 14))
                  : Icon(fallback, size: 15, color: scheme.onSurfaceVariant),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  p.title.isEmpty ? (widget.zh ? '无标题' : 'Untitled') : p.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildTreeRows(BuildContext context, OutlineTreeNode node) {
    final ctrl = widget.controller;
    final p = node.page;
    final hasChildren = node.children.isNotEmpty;
    final expanded = _expandedIds.contains(p.id);
    final active = ctrl.activePage?.id == p.id;
    final scheme = Theme.of(context).colorScheme;
    final zh = widget.zh;

    Widget rowContent({bool highlightDrop = false}) => Container(
      margin: const EdgeInsets.symmetric(vertical: 1),
      padding: EdgeInsets.only(left: (node.depth * 14.0).clamp(0.0, 84.0)),
      decoration: BoxDecoration(
        color: highlightDrop
            ? scheme.primary.withValues(alpha: 0.16)
            : (active
                  ? scheme.primaryContainer.withValues(alpha: 0.55)
                  : null),
        borderRadius: BorderRadius.circular(8),
        border: highlightDrop
            ? Border.all(color: scheme.primary, width: 1.5)
            : null,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => widget.onSelectPage(p.id),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 5, 2, 5),
          child: Row(
            children: [
              SizedBox(
                width: 20,
                height: 20,
                child: hasChildren
                    ? InkWell(
                        onTap: () => setState(() {
                          if (!_expandedIds.remove(p.id)) {
                            _expandedIds.add(p.id);
                          }
                        }),
                        child: Icon(
                          expanded
                              ? Icons.expand_more_rounded
                              : Icons.chevron_right_rounded,
                          size: 16,
                          color: scheme.onSurfaceVariant,
                        ),
                      )
                    : null,
              ),
              p.icon.isNotEmpty
                  ? Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Text(p.icon, style: const TextStyle(fontSize: 14)),
                    )
                  : Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Icon(
                        Icons.description_outlined,
                        size: 15,
                        color: active ? scheme.primary : scheme.onSurfaceVariant,
                      ),
                    ),
              Expanded(
                child: Text(
                  p.title.isEmpty ? (zh ? '无标题' : 'Untitled') : p.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                    color: active ? scheme.onPrimaryContainer : scheme.onSurface,
                  ),
                ),
              ),
              if (!ctrl.readOnly) ...[
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () {
                    _expandedIds.add(p.id);
                    widget.onCreatePage(parentId: p.id);
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: Icon(
                      Icons.add_rounded,
                      size: 15,
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  padding: EdgeInsets.zero,
                  iconSize: 16,
                  icon: Icon(
                    Icons.more_horiz_rounded,
                    size: 16,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
                  ),
                  onSelected: (action) => _handlePageAction(p, action),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'child',
                      child: Text(zh ? '新建子页面' : 'New sub-page'),
                    ),
                    PopupMenuItem(
                      value: 'pin',
                      child: Text(
                        p.pinned
                            ? (zh ? '取消置顶' : 'Unpin')
                            : (zh ? '置顶' : 'Pin'),
                      ),
                    ),
                    PopupMenuItem(
                      value: 'icon',
                      child: Text(zh ? '更换图标' : 'Change icon'),
                    ),
                    PopupMenuItem(
                      value: 'move',
                      child: Text(zh ? '移动到...' : 'Move to...'),
                    ),
                    PopupMenuItem(
                      value: 'dup',
                      child: Text(zh ? '复制页面' : 'Duplicate'),
                    ),
                    PopupMenuItem(
                      value: 'archive',
                      child: Text(zh ? '归档' : 'Archive'),
                    ),
                    const PopupMenuDivider(),
                    PopupMenuItem(
                      value: 'trash',
                      child: Text(
                        zh ? '移到回收站' : 'Move to trash',
                        style: TextStyle(color: scheme.error),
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
        onWillAcceptWithDetails: (details) => details.data != p.id,
        onAcceptWithDetails: (details) {
          _expandedIds.add(p.id);
          ctrl.movePage(details.data, newParentId: p.id);
        },
        builder: (context, candidates, _) {
          return LongPressDraggable<String>(
            data: p.id,
            feedback: Material(
              elevation: 6,
              borderRadius: BorderRadius.circular(8),
              color: scheme.surfaceContainerHighest,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Text(
                  '${p.icon.isEmpty ? '📄' : p.icon} ${p.title.isEmpty ? 'Untitled' : p.title}',
                  style: TextStyle(fontSize: 13, color: scheme.onSurface),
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
        for (final child in node.children) ..._buildTreeRows(context, child),
    ];
  }

  Future<void> _handlePageAction(OutlinePageSummary p, String action) async {
    final ctrl = widget.controller;
    switch (action) {
      case 'child':
        _expandedIds.add(p.id);
        widget.onCreatePage(parentId: p.id);
      case 'pin':
        await ctrl.togglePinPage(p.id);
      case 'icon':
        final icon = await showOutlineEmojiPicker(context, zh: widget.zh);
        if (icon != null) await ctrl.setPageIcon(p.id, icon);
      case 'move':
        final picked = await showOutlineMoveParentPicker(
          context,
          zh: widget.zh,
          pages: ctrl.activePages,
          movingPageId: p.id,
        );
        if (picked != null) {
          await ctrl.movePage(p.id, newParentId: picked.parentId);
        }
      case 'dup':
        await ctrl.duplicatePage(p.id);
      case 'archive':
        await ctrl.archivePage(p.id, archived: true);
      case 'trash':
        final ok = await showConfirmDialog(
          context,
          title: widget.zh ? '移到回收站？' : 'Move to trash?',
          content: Text(
            widget.zh
                ? '该页面及其子页面将移入回收站。'
                : 'This page and its sub-pages will be moved to trash.',
          ),
          confirmLabel: widget.zh ? '移到回收站' : 'Move to trash',
          destructive: true,
        );
        if (ok) await ctrl.trashPage(p.id);
    }
  }
}
