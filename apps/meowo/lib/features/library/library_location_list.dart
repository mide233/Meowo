part of 'library_screen.dart';

class LibraryLocationList extends StatelessWidget {
  const LibraryLocationList({
    super.key,
    required this.workspace,
    required this.onChanged,
    this.scrollController,
    this.showCreateButton = true,
  });

  final WorkspaceController workspace;
  final VoidCallback onChanged;
  final ScrollController? scrollController;
  final bool showCreateButton;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: workspace.catalogListenable,
      builder: (context, _) {
        final l10n = context.l10n;
        final scheme = Theme.of(context).colorScheme;
        final folders = _flatten(workspace.folders, null, 0);
        const double primaryStride = MeowoControl.sidebarRowHeight;
        final int primarySelectedIndex = workspace.selectedFolderId != null
            ? -1
            : switch (workspace.filter) {
                LibraryFilter.all => 0,
                LibraryFilter.favorites => 1,
                LibraryFilter.trash => 2,
                LibraryFilter.uncategorized => -1,
              };
        return ListView(
      controller: scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      children: [
        Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _LocationTile(
                  icon: Icons.auto_stories_outlined,
                  activeIcon: Icons.auto_stories,
                  label: l10n.allDocuments,
                  count: workspace.allDocumentCount,
                  selected: primarySelectedIndex == 0,
                  height: primaryStride,
                  onTap: () {
                    onChanged();
                    unawaited(workspace.setFilter(LibraryFilter.all));
                  },
                ),
                _LocationTile(
                  icon: Icons.star_outline,
                  activeIcon: Icons.star,
                  label: l10n.favorites,
                  count: workspace.favoriteDocumentCount,
                  selected: primarySelectedIndex == 1,
                  height: primaryStride,
                  onTap: () {
                    onChanged();
                    unawaited(workspace.setFilter(LibraryFilter.favorites));
                  },
                ),
                _LocationTile(
                  icon: Icons.delete_outline,
                  activeIcon: Icons.delete,
                  label: l10n.trash,
                  count: workspace.trashDocumentCount,
                  selected: primarySelectedIndex == 2,
                  height: primaryStride,
                  onTap: () {
                    onChanged();
                    unawaited(workspace.setFilter(LibraryFilter.trash));
                  },
                ),
              ],
            ),
            MeowoSidebarIndicator(
              selectedIndex: primarySelectedIndex,
              stride: primaryStride,
              startInset: 0,
              indicatorWidth: 3.0,
              indicatorHeight: 18.0,
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                l10n.folders,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            if (showCreateButton)
              IconButton(
                tooltip: l10n.newFolder,
                visualDensity: VisualDensity.compact,
                onPressed: workspace.readOnly
                    ? null
                    : () => _showFolderDialog(
                        context,
                        workspace,
                        parentId: null,
                        existing: null,
                      ),
                icon: const Icon(Icons.create_new_folder_outlined, size: 19),
              ),
          ],
        ),
        _RootFolderTile(
          workspace: workspace,
          onChanged: onChanged,
        ),
        if (folders.isEmpty && showCreateButton)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 10),
            child: InkWell(
              borderRadius: BorderRadius.circular(MeowoRadius.sm),
              onTap: workspace.readOnly
                  ? null
                  : () => _showFolderDialog(
                      context,
                      workspace,
                      parentId: null,
                      existing: null,
                    ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.add_circle_outline,
                      size: MeowoIconSize.xs,
                      color: workspace.readOnly
                          ? scheme.onSurfaceVariant
                          : scheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      l10n.newFolder,
                      style: MeowoType.captionStyle(
                        workspace.readOnly
                            ? scheme.onSurfaceVariant
                            : scheme.primary,
                        weight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
        else
          for (final entry in folders)
            _FolderTile(
              workspace: workspace,
              folder: entry.folder,
              depth: entry.depth,
              onChanged: onChanged,
            ),
      ],
    );
      },
    );
  }

  static List<({FolderInfo folder, int depth})> _flatten(
    List<FolderInfo> folders,
    String? parentId,
    int depth,
  ) {
    final result = <({FolderInfo folder, int depth})>[];
    final children = folders.where((folder) => folder.parentId == parentId).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    for (final folder in children) {
      result.add((folder: folder, depth: depth));
      if (depth < 2) result.addAll(_flatten(folders, folder.id, depth + 1));
    }
    return result;
  }

  static Future<void> _showFolderDialog(
    BuildContext context,
    WorkspaceController workspace, {
    required String? parentId,
    required FolderInfo? existing,
  }) async {
    final l10n = context.l10n;
    final result = await showTextInputDialog(
      context,
      title: existing == null ? l10n.newFolder : l10n.renameFolder,
      initialValue: existing?.name ?? '',
      labelText: l10n.folderName,
      maxLength: 80,
      maxUtf8Bytes: 200,
      emptyErrorText: l10n.folderNameRequired,
      confirmLabel: existing == null ? l10n.create : l10n.save,
      selectAllOnFocus: existing != null,
    );
    if (result == null || result.trim().isEmpty) return;
    try {
      if (existing == null) {
        await workspace.createFolder(result.trim(), parentId: parentId);
      } else {
        await workspace.renameFolder(existing.id, result.trim());
      }
    } catch (error) {
      if (!context.mounted) return;
      final message = describeError(context.l10n, error);
      await showMessageDialog(context, message);
    }
  }
}

class _LocationTile extends StatelessWidget {
  const _LocationTile({
    required this.icon,
    this.activeIcon,
    required this.label,
    this.count,
    required this.selected,
    required this.onTap,
    this.height = 44.0,
  });

  final IconData icon;
  final IconData? activeIcon;
  final String label;
  final int? count;
  final bool selected;
  final VoidCallback onTap;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduced = MeowoMotion.reduce(context);
    final showCount = count != null && count! > 0;
    final shape = MeowoSurface.superellipse(12);
    return SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: MeowoPressScale(
          child: AnimatedContainer(
            duration: reduced ? Duration.zero : MeowoMotion.exitFast,
            curve: MeowoMotion.standard,
            decoration: ShapeDecoration(
              color: selected
                  ? scheme.onSurface.withValues(alpha: 0.075)
                  : Colors.transparent,
              shape: shape,
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                customBorder: shape,
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(14, 0, 12, 0),
                  child: Row(
                    children: [
                      Icon(
                        selected ? (activeIcon ?? icon) : icon,
                        size: MeowoIconSize.md,
                        color: selected
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeowoType.labelStyle(
                            scheme.onSurface,
                            weight:
                                selected ? FontWeight.w600 : FontWeight.w500,
                          ),
                        ),
                      ),
                      if (showCount)
                        Text(
                          '$count',
                          style: MeowoType.captionStyle(
                            selected
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                            weight:
                                selected ? FontWeight.w600 : FontWeight.w500,
                            tabularFigures: true,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RootFolderTile extends StatelessWidget {
  const _RootFolderTile({
    required this.workspace,
    required this.onChanged,
  });

  final WorkspaceController workspace;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final reduced = MeowoMotion.reduce(context);
    final selected =
        workspace.selectedFolderId == null &&
        workspace.filter == LibraryFilter.uncategorized;
    final count = workspace.uncategorizedDocumentCount;
    final shape = MeowoSurface.superellipse(12);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Stack(
        alignment: AlignmentDirectional.centerStart,
        children: [
          AnimatedContainer(
            duration: reduced ? Duration.zero : MeowoMotion.exitFast,
            curve: MeowoMotion.standard,
            decoration: ShapeDecoration(
              color: selected
                  ? scheme.onSurface.withValues(alpha: 0.075)
                  : Colors.transparent,
              shape: shape,
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: const ValueKey('library-root-folder-tile'),
                customBorder: shape,
                onTap: () {
                  onChanged();
                  unawaited(workspace.setFilter(LibraryFilter.uncategorized));
                },
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14.0, 8, 12, 8),
                  child: Row(
                    children: [
                      Icon(
                        selected ? Icons.home_rounded : Icons.home_outlined,
                        size: MeowoIconSize.sm,
                        color: selected
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          l10n.rootFolder,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeowoType.labelStyle(
                            scheme.onSurface,
                            weight: selected
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                      if (count > 0)
                        Text(
                          '$count',
                          style: MeowoType.captionStyle(
                            selected
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                            weight: selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            tabularFigures: true,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          PositionedDirectional(
            start: 0,
            child: IgnorePointer(
              child: AnimatedScale(
                scale: selected ? 1.0 : 0.35,
                duration: reduced ? Duration.zero : MeowoMotion.enterFast,
                curve: MeowoMotion.standard,
                child: AnimatedContainer(
                  duration: reduced ? Duration.zero : MeowoMotion.exitFast,
                  curve: MeowoMotion.standard,
                  width: 3,
                  height: 16,
                  decoration: ShapeDecoration(
                    color: scheme.primary.withValues(alpha: selected ? 1.0 : 0.0),
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FolderTile extends StatelessWidget {
  const _FolderTile({
    required this.workspace,
    required this.folder,
    required this.depth,
    required this.onChanged,
  });

  final WorkspaceController workspace;
  final FolderInfo folder;
  final int depth;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final reduced = MeowoMotion.reduce(context);
    final selected = workspace.selectedFolderId == folder.id;
    final depthOfFolder = depth + 1;
    final shape = MeowoSurface.superellipse(12);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Stack(
        alignment: AlignmentDirectional.centerStart,
        children: [
          AnimatedContainer(
            duration: reduced ? Duration.zero : MeowoMotion.exitFast,
            curve: MeowoMotion.standard,
            decoration: ShapeDecoration(
              color: selected
                  ? scheme.onSurface.withValues(alpha: 0.075)
                  : Colors.transparent,
              shape: shape,
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                customBorder: shape,
                onTap: () {
                  onChanged();
                  unawaited(workspace.setFolder(folder.id));
                },
                child: Padding(
                  padding: EdgeInsets.fromLTRB(14.0 + depth * 16, 4, 4, 4),
                  child: Row(
                    children: [
                      Icon(
                        selected ? Icons.folder : Icons.folder_outlined,
                        size: MeowoIconSize.sm,
                        color: selected
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          folder.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeowoType.labelStyle(
                            scheme.onSurface,
                            weight: selected
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                      if (workspace.folderDocumentCount(folder.id) > 0)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(end: 2),
                          child: Text(
                            '${workspace.folderDocumentCount(folder.id)}',
                            style: MeowoType.captionStyle(
                              selected
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                              weight: selected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              tabularFigures: true,
                            ),
                          ),
                        ),
                      MeowoAnchoredMenuButton<String>(
                        tooltip: l10n.more,
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.more_vert),
                        iconSize: MeowoIconSize.sm,
                        iconConstraints: MeowoControl.cardIconConstraints,
                        constraints: const BoxConstraints(
                          minWidth: 168,
                          maxWidth: 224,
                        ),
                        onSelected: (value) {
                    switch (value) {
                      case 'open':
                        onChanged();
                        unawaited(workspace.setFolder(folder.id));
                      case 'subfolder':
                        LibraryLocationList._showFolderDialog(
                          context,
                          workspace,
                          parentId: folder.id,
                          existing: null,
                        );
                      case 'rename':
                        LibraryLocationList._showFolderDialog(
                          context,
                          workspace,
                          parentId: null,
                          existing: folder,
                        );
                      case 'delete':
                        _deleteFolder(context);
                    }
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: 'open',
                      child: MeowoMenuRow(
                        icon: Icons.folder_open_outlined,
                        label: l10n.open,
                      ),
                    ),
                    if (!workspace.readOnly && depthOfFolder < 3)
                      PopupMenuItem(
                        value: 'subfolder',
                        child: MeowoMenuRow(
                          icon: Icons.create_new_folder_outlined,
                          label: l10n.newFolder,
                        ),
                      ),
                    if (!workspace.readOnly) ...[
                      PopupMenuItem(
                        value: 'rename',
                        child: MeowoMenuRow(
                          icon: Icons.drive_file_rename_outline,
                          label: l10n.rename,
                        ),
                      ),
                      const PopupMenuDivider(),
                      PopupMenuItem(
                        value: 'delete',
                        child: MeowoMenuRow(
                          icon: Icons.delete_outline,
                          label: l10n.delete,
                          destructive: true,
                        ),
                      ),
                    ],
                  ],
                ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          PositionedDirectional(
            start: 0,
            child: IgnorePointer(
              child: AnimatedScale(
                scale: selected ? 1.0 : 0.35,
                duration: reduced ? Duration.zero : MeowoMotion.enterFast,
                curve: MeowoMotion.standard,
                child: AnimatedContainer(
                  duration: reduced ? Duration.zero : MeowoMotion.exitFast,
                  curve: MeowoMotion.standard,
                  width: 3,
                  height: 16,
                  decoration: ShapeDecoration(
                    color: scheme.primary.withValues(alpha: selected ? 1.0 : 0.0),
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteFolder(BuildContext context) async {
    final l10n = context.l10n;
    final result = await showConfirmDialog(
      context,
      title: l10n.deleteFolder,
      content: Text(l10n.deleteFolderBody),
      confirmLabel: l10n.delete,
    );
    if (!result) return;
    try {
      await workspace.deleteFolder(folder.id);
    } catch (error) {
      if (!context.mounted) return;
      await showMessageDialog(context, describeError(context.l10n, error));
    }
  }
}

