part of 'library_screen.dart';

extension _LibraryScreenActions on LibraryScreenState {
  Future<void> _customizeCover(DocumentSummary doc) async {
    if (workspace.readOnly || doc.kind == DocumentKind.book) return;
    final picked = await showCoverStudioSheet(
      context,
      documentTitle: doc.title,
      initial: _coverThemeFor(doc),
    );
    if (picked == null || !mounted) return;
    try {
      final encoded = picked.isCustom ? picked.encode() : null;
      workspace.setCoverSetting(doc.id, encoded);
      _setState(() {
        _customCovers[doc.id] = (
          raw: encoded,
          theme: picked.isCustom ? picked : null,
        );
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(describeError(context.l10n, e))));
    }
  }

  Widget _buildDocumentCard(
    BuildContext context,
    DocumentSummary document, {
    bool compactRow = false,
    bool heroSpotlight = false,
  }) {
    final folder = workspace.loadedFolderId == null
        ? workspace.folderById(document.folderId)
        : null;
    return _DocumentCard(
      key: ValueKey('lib-doc-${document.id}'),
      document: document,
      coverCache: _coverCache,
      customCover: _coverThemeFor(document),
      compactRow: compactRow,
      heroSpotlight: heroSpotlight,
      readingPosition: workspace.readingPositionFor(document.id),
      readOnly: workspace.readOnly,
      selectionMode: _selecting,
      selected: _selected.contains(document.id),
      snippet: _visibleSnippetFor(document),
      folderName: folder?.name,
      onOpenFolder: folder == null
          ? null
          : () {
              _clearSelection();
              unawaited(_guard(() => workspace.setFolder(folder.id)));
            },
      onToggleFavorite: (!workspace.readOnly && !document.isDeleted)
          ? () {
              unawaited(HapticFeedback.selectionClick());
              unawaited(_guard(() => workspace.toggleFavorite(document.id)));
            }
          : null,
      onTap: () {
        if (_selecting) {
          _toggleSelection(document.id);
        } else if (!document.isDeleted) {
          unawaited(_guard(() => workspace.openDocument(document.id)));
        }
      },
      onLongPress: workspace.readOnly ? null : () => _startSelection(document.id),
      onToggleSelection: () => _toggleSelection(document.id),
      onMenu: (value) => _handleDocumentMenu(document, value),
    );
  }

  Widget _viewToggleButton(BuildContext context) {
    final l10n = context.l10n;
    return IconButton(
      key: const ValueKey('library-view-toggle'),
      tooltip: _listView ? l10n.viewGrid : l10n.viewList,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: MeowoControl.toolbarIconConstraints,
      onPressed: () => _setState(() => _listView = !_listView),
      icon: MeowoIconSwap(
        child: Icon(
          _listView ? Icons.grid_view_outlined : Icons.view_agenda_outlined,
          key: ValueKey(_listView),
          size: MeowoIconSize.md,
        ),
      ),
    );
  }

  Widget _wrapCardEntrance({required int index, required Widget child}) {
    // Animate every initial viewport card during the destination entrance
    // window (including tall portrait screens showing 12-18 cards at once);
    // once settled past `_destEntranceCutoff`, scrolling never replays fades.
    if (index >= 24) return child;
    final cutoff = _destEntranceCutoff;
    if (cutoff != null && DateTime.now().isAfter(cutoff)) return child;
    return _LibraryCardEntrance(
      index: index,
      direction: _destDirection,
      child: child,
    );
  }

  bool _shouldShowHeroSpotlight({
    required double availableWidth,
    required int docCount,
  }) {
    final sortAllowsHero =
        workspace.sort == LibrarySort.updated ||
        workspace.sort == LibrarySort.opened;
    return availableWidth >= 600 &&
        !_listView &&
        !_selecting &&
        sortAllowsHero &&
        workspace.loadedFilter == LibraryFilter.all &&
        workspace.loadedFolderId == null &&
        workspace.query.trim().isEmpty &&
        docCount >= 2;
  }

  Widget _buildList(BuildContext context, {required bool wide}) {
    final destKey = _loadedDestKey;
    final viewKey = ValueKey(
      'dest-$destKey-$_listView-${workspace.documents.isEmpty}',
    );
    Widget content;
    if (workspace.loading &&
        workspace.documents.isEmpty &&
        !workspace.catalogInitialized) {
      content = const Center(
        key: ValueKey('lib-loading'),
        child: CircularProgressIndicator(),
      );
    } else if (workspace.documents.isEmpty) {
      content = Center(
        key: ValueKey('lib-empty-$destKey'),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            24,
            24 + widget.topContentInset,
            24,
            24 + widget.bottomContentInset,
          ),
          child: _buildEmptyStateContent(context),
        ),
      );
    } else if (_listView) {
      final hPad = paneHorizontalPadding(context, wide: wide);
      content = ListView.separated(
        key: viewKey,
        padding: EdgeInsets.fromLTRB(
          hPad,
          4 + widget.topContentInset,
          hPad,
          28 + widget.bottomContentInset,
        ),
        itemCount: workspace.documents.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) => _wrapCardEntrance(
          index: index,
          child: _buildDocumentCard(
            context,
            workspace.documents[index],
            compactRow: true,
          ),
        ),
      );
    } else {
      final hPad = paneHorizontalPadding(context, wide: wide);
      final docs = workspace.documents;
      content = LayoutBuilder(
        key: viewKey,
        builder: (context, constraints) {
          final availW = constraints.maxWidth - (hPad * 2);
          final showHero =
              wide &&
              _shouldShowHeroSpotlight(
                availableWidth: constraints.maxWidth,
                docCount: docs.length,
              );
          final delegate = _gridDelegate(
            context,
            availableWidth: availW,
          );
          if (!showHero) {
            return GridView.builder(
              padding: EdgeInsets.fromLTRB(
                hPad,
                6 + widget.topContentInset,
                hPad,
                28 + widget.bottomContentInset,
              ),
              gridDelegate: delegate,
              itemCount: docs.length,
              itemBuilder: (context, index) => _wrapCardEntrance(
                index: index,
                child: _buildDocumentCard(context, docs[index]),
              ),
            );
          }
          final remaining = docs.sublist(1);
          return CustomScrollView(
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  hPad,
                  6 + widget.topContentInset,
                  hPad,
                  14,
                ),
                sliver: SliverToBoxAdapter(
                  child: _wrapCardEntrance(
                    index: 0,
                    child: _buildDocumentCard(
                      context,
                      docs.first,
                      heroSpotlight: true,
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  hPad,
                  0,
                  hPad,
                  28 + widget.bottomContentInset,
                ),
                sliver: SliverGrid(
                  gridDelegate: delegate,
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => _wrapCardEntrance(
                      index: index + 1,
                      child: _buildDocumentCard(context, remaining[index]),
                    ),
                    childCount: remaining.length,
                  ),
                ),
              ),
            ],
          );
        },
      );
    }
    final Widget destinationBody;
    final showFolderBar =
        wide && workspace.loadedFolderId != null && !_selecting;
    final showTrashBar =
        wide &&
        workspace.loadedFilter == LibraryFilter.trash &&
        !_selecting &&
        !workspace.readOnly &&
        workspace.documents.isNotEmpty;
    if (showFolderBar || showTrashBar) {
      destinationBody = Column(
        key: ValueKey('dest-wrap-$destKey-$_listView-${workspace.documents.isEmpty}'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showFolderBar) _buildFolderHeaderBar(context),
          if (showTrashBar) _buildTrashAction(context, wide: true),
          Expanded(child: content),
        ],
      );
    } else {
      destinationBody = content;
    }
    return _LibraryDestinationSwitcher(
      direction: _destDirection,
      child: destinationBody,
    );
  }

  Widget _searchField(BuildContext context) {
    final l10n = context.l10n;
    return MeowoPillSearchField(
      controller: _search,
      hintText: l10n.searchHint,
      clearTooltip: l10n.searchClear,
      clearButtonKey: const ValueKey('search-clear-btn'),
      onChanged: (value) {
        if (_selecting) _clearSelection();
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 260), () {
          unawaited(_guard(() => workspace.setQuery(value)));
        });
      },
      onClear: () {
        _search.clear();
        _debounce?.cancel();
        _clearSelection();
        unawaited(_guard(() => workspace.setQuery('')));
      },
    );
  }

  Widget _sortButton(BuildContext context) {
    final l10n = context.l10n;
    return MeowoAnchoredMenuButton<LibrarySort>(
      tooltip: l10n.sortBy,
      icon: const Icon(Icons.sort, size: MeowoIconSize.md),
      iconSize: MeowoIconSize.md,
      constraints: const BoxConstraints(minWidth: 196, maxWidth: 260),
      onSelected: (value) {
        _clearSelection();
        unawaited(_guard(() => workspace.setSort(value)));
      },
      itemBuilder: (context) => [
        CheckedPopupMenuItem(
          value: LibrarySort.updated,
          checked: workspace.sort == LibrarySort.updated,
          child: Text(l10n.sortUpdated),
        ),
        CheckedPopupMenuItem(
          value: LibrarySort.opened,
          checked: workspace.sort == LibrarySort.opened,
          child: Text(l10n.sortRecentlyOpened),
        ),
        CheckedPopupMenuItem(
          value: LibrarySort.created,
          checked: workspace.sort == LibrarySort.created,
          child: Text(l10n.sortCreated),
        ),
        CheckedPopupMenuItem(
          value: LibrarySort.title,
          checked: workspace.sort == LibrarySort.title,
          child: Text(l10n.sortTitle),
        ),
      ],
    );
  }

  Widget _selectButton(BuildContext context) {
    final visible = workspace.documents.isNotEmpty && !workspace.readOnly;
    final l10n = context.l10n;
    return MeowoScaleSwitcher(
      scaleBegin: 0.88,
      sizeReverseDuration: MeowoMotion.exitFast,
      child: visible
            ? Padding(
                key: const ValueKey('library-select-btn'),
                padding: const EdgeInsetsDirectional.only(start: 4),
                child: IconButton(
                  tooltip: _selecting ? l10n.clearSelection : l10n.select,
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: MeowoControl.toolbarIconConstraints,
                  onPressed: () =>
                      _selecting ? _clearSelection() : _startSelection(),
                  icon: MeowoIconSwap(
                    child: Icon(
                      _selecting ? Icons.close : Icons.checklist,
                      key: ValueKey(_selecting),
                      size: MeowoIconSize.md,
                    ),
                  ),
                ),
              )
            : const SizedBox.shrink(key: ValueKey('library-select-hidden')),
    );
  }

  Widget _organizeMenuButton(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return MeowoAnchoredMenuButton<String>(
      key: const ValueKey('library-organize-menu'),
      tooltip: l10n.sortBy,
      icon: Icon(
        Icons.tune_rounded,
        size: MeowoIconSize.md,
        color: _selecting ? scheme.primary : scheme.onSurfaceVariant,
      ),
      constraints: const BoxConstraints(minWidth: 212, maxWidth: 268),
      onSelected: (value) {
        switch (value) {
          case 'view':
            _setState(() => _listView = !_listView);
          case 'select':
            if (_selecting) {
              _clearSelection();
            } else {
              _startSelection();
            }
          case 'sort_updated':
            unawaited(_guard(() => workspace.setSort(LibrarySort.updated)));
          case 'sort_opened':
            unawaited(_guard(() => workspace.setSort(LibrarySort.opened)));
          case 'sort_created':
            unawaited(_guard(() => workspace.setSort(LibrarySort.created)));
          case 'sort_title':
            unawaited(_guard(() => workspace.setSort(LibrarySort.title)));
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: 'view',
          child: MeowoMenuRow(
            icon: _listView
                ? Icons.grid_view_outlined
                : Icons.view_agenda_outlined,
            label: _listView ? l10n.viewGrid : l10n.viewList,
          ),
        ),
        if (!workspace.readOnly && workspace.documents.isNotEmpty)
          PopupMenuItem(
            value: 'select',
            child: MeowoMenuRow(
              icon: _selecting ? Icons.close : Icons.checklist_outlined,
              label: _selecting ? l10n.clearSelection : l10n.select,
            ),
          ),
        const PopupMenuDivider(height: 10),
        CheckedPopupMenuItem(
          value: 'sort_updated',
          checked: workspace.sort == LibrarySort.updated,
          child: Text(l10n.sortUpdated),
        ),
        CheckedPopupMenuItem(
          value: 'sort_opened',
          checked: workspace.sort == LibrarySort.opened,
          child: Text(l10n.sortRecentlyOpened),
        ),
        CheckedPopupMenuItem(
          value: 'sort_created',
          checked: workspace.sort == LibrarySort.created,
          child: Text(l10n.sortCreated),
        ),
        CheckedPopupMenuItem(
          value: 'sort_title',
          checked: workspace.sort == LibrarySort.title,
          child: Text(l10n.sortTitle),
        ),
      ],
    );
  }

  Widget _newButton(BuildContext context, {bool compact = false}) {
    final l10n = context.l10n;
    return MeowoAnchoredMenuButton<String>(
      tooltip: l10n.newDocument,
      enabled: !workspace.readOnly,
      constraints: const BoxConstraints(minWidth: 216, maxWidth: 276),
      onSelected: (value) {
        switch (value) {
          case 'paged':
            unawaited(_createDialog(DocumentKind.paged));
          case 'infinite':
            unawaited(_createDialog(DocumentKind.infinite));
          case 'outline':
            unawaited(_createDialog(DocumentKind.outline));
          case 'import_pdf':
            unawaited(_guard(() => _pickAndImport(ImportKind.pdf)));
          case 'import_epub':
            unawaited(_guard(() => _pickAndImport(ImportKind.epub)));
          case 'import_md':
            unawaited(_guard(() => _pickAndImport(ImportKind.markdown)));
          case 'import_md_tree':
            unawaited(_guard(_importMarkdownFolder));
          case 'import_meowo':
            unawaited(_guard(() => _pickAndImport(ImportKind.meowo)));
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: 'paged',
          child: MeowoMenuRow(
            icon: Icons.description_outlined,
            label: l10n.newPaged,
          ),
        ),
        PopupMenuItem(
          value: 'infinite',
          child: MeowoMenuRow(
            icon: Icons.open_with,
            label: l10n.newInfinite,
          ),
        ),
        PopupMenuItem(
          value: 'outline',
          child: MeowoMenuRow(
            icon: Icons.account_tree_outlined,
            label: l10n.newOutline,
          ),
        ),
        if (!workspace.importing) ...[
          const PopupMenuDivider(height: 10),
          PopupMenuItem(
            value: 'import_pdf',
            child: MeowoMenuRow(
              icon: Icons.picture_as_pdf_outlined,
              label: l10n.importPdf,
            ),
          ),
          PopupMenuItem(
            value: 'import_epub',
            child: MeowoMenuRow(
              icon: Icons.menu_book_outlined,
              label: l10n.importEpub,
            ),
          ),
          PopupMenuItem(
            value: 'import_md',
            child: MeowoMenuRow(
              icon: Icons.code,
              label: l10n.importMarkdown,
            ),
          ),
          PopupMenuItem(
            value: 'import_md_tree',
            child: MeowoMenuRow(
              icon: Icons.drive_folder_upload_outlined,
              label: l10n.importMarkdownFolder,
            ),
          ),
          PopupMenuItem(
            value: 'import_meowo',
            child: MeowoMenuRow(
              icon: Icons.inventory_2_outlined,
              label: l10n.importMeowo,
            ),
          ),
        ],
      ],
      child: Container(
        constraints: const BoxConstraints(
          minHeight: MeowoControl.compactHeight,
        ),
        padding: compact
            ? const EdgeInsets.symmetric(horizontal: 9, vertical: 6)
            : const EdgeInsetsDirectional.fromSTEB(10, 6, 14, 6),
        decoration: ShapeDecoration(
          color: workspace.readOnly
              ? Theme.of(context).colorScheme.surfaceContainerHighest
              : Theme.of(context).colorScheme.primary,
          shape: MeowoSurface.superellipse(MeowoRadius.sm),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.add,
              size: MeowoIconSize.sm,
              color: workspace.readOnly
                  ? Theme.of(context).colorScheme.onSurfaceVariant
                  : Theme.of(context).colorScheme.onPrimary,
            ),
            if (!compact) ...[
              const SizedBox(width: 5),
              Text(
                l10n.newDocument,
                style: MeowoType.labelStyle(
                  workspace.readOnly
                      ? Theme.of(context).colorScheme.onSurfaceVariant
                      : Theme.of(context).colorScheme.onPrimary,
                  weight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _selectionBar(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final trash = workspace.loadedFilter == LibraryFilter.trash;
    final docs = _selectedDocuments;
    final allFavorite = docs.isNotEmpty && docs.every((doc) => doc.favorite);
    final empty = docs.isEmpty;
    return Card(
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: MeowoHorizontalFade(
          fadeColor: scheme.secondaryContainer,
          leadingWidth: 14,
          trailingWidth: 22,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsetsDirectional.only(end: 14),
            child: Row(
              children: [
                Text(
                  l10n.selectedCount(docs.length),
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(width: 8),
                TextButton(onPressed: _selectAll, child: Text(l10n.selectAll)),
                TextButton(
                  onPressed: _clearSelection,
                  child: Text(l10n.clearSelection),
                ),
                if (trash) ...[
                  OutlinedButton.icon(
                    onPressed: empty ? null : () => _guard(_bulkRestore),
                    icon: const Icon(Icons.restore, size: 18),
                    label: Text(l10n.restore),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton.icon(
                    onPressed: empty ? null : () => _guard(_bulkPurge),
                    icon: const Icon(Icons.delete_forever_outlined, size: 18),
                    label: Text(l10n.deleteForever),
                  ),
                ] else ...[
                  OutlinedButton.icon(
                    onPressed: empty
                        ? null
                        : () => _guard(() => _bulkFavorite(!allFavorite)),
                    icon: Icon(
                      allFavorite ? Icons.star_outline : Icons.star,
                      size: 18,
                    ),
                    label: Text(allFavorite ? l10n.unfavorite : l10n.favorite),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton.icon(
                    onPressed: empty ? null : () => _guard(_bulkMove),
                    icon: const Icon(Icons.drive_file_move_outline, size: 18),
                    label: Text(l10n.move),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton.icon(
                    onPressed: empty ? null : () => _guard(_bulkTrash),
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: Text(l10n.moveToTrash),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _currentLocationTitle(BuildContext context) {
    final l10n = context.l10n;
    if (workspace.loadedFolderId != null) {
      return _folderName(workspace.loadedFolderId!);
    }
    return switch (workspace.loadedFilter) {
      LibraryFilter.all => l10n.allDocuments,
      LibraryFilter.favorites => l10n.favorites,
      LibraryFilter.trash => l10n.trash,
      LibraryFilter.uncategorized => l10n.rootFolder,
    };
  }

  String _folderName(String id) {
    for (final folder in workspace.folders) {
      if (folder.id == id) return folder.name;
    }
    return context.l10n.folders;
  }

  // ---------------------------------------------------------------------------
  // Navigation and settings
  // ---------------------------------------------------------------------------

  Future<void> _showSettings() => showMeowoSettingsDialog(context, workspace);

  // ---------------------------------------------------------------------------
  // Folder helpers
  // ---------------------------------------------------------------------------

  Future<String?> _pickFolderDialog({String? title}) async {
    final l10n = context.l10n;
    final result = await showMeowoDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title ?? l10n.moveToFolder),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(Icons.home_outlined),
                  title: Text(l10n.rootFolder),
                  onTap: () => Navigator.pop(dialogContext, ''),
                ),
                for (final folder in _flattenFolders())
                  ListTile(
                    contentPadding: EdgeInsets.only(left: 16.0 + folder.depth * 18, right: 8),
                    leading: const Icon(Icons.folder_outlined, size: 20),
                    title: Text(folder.folder.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () => Navigator.pop(dialogContext, folder.folder.id),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(l10n.cancel)),
        ],
      ),
    );
    return result;
  }

  List<({FolderInfo folder, int depth})> _flattenFolders() {
    final result = <({FolderInfo folder, int depth})>[];
    void visit(String? parentId, int depth) {
      final children = workspace.folders.where((folder) => folder.parentId == parentId).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      for (final folder in children) {
        result.add((folder: folder, depth: depth));
        if (depth < 2) visit(folder.id, depth + 1);
      }
    }

    visit(null, 0);
    return result;
  }

  // ---------------------------------------------------------------------------
  // Document actions
  // ---------------------------------------------------------------------------

  Future<void> _handleDocumentMenu(DocumentSummary doc, String value) async {
    final l10n = context.l10n;
    switch (value) {
      case 'open':
        await _guard(() => workspace.openDocument(doc.id));
      case 'favorite':
        await _guard(() => workspace.toggleFavorite(doc.id));
      case 'rename':
        final result = await showTextInputDialog(
          context,
          title: l10n.renameDocument,
          initialValue: doc.title,
          maxLength: 200,
          maxUtf8Bytes: 500,
          emptyErrorText: l10n.titleRequired,
          selectAllOnFocus: true,
        );
        if (result != null && result.trim().isNotEmpty) {
          await _guard(() => workspace.renameDocument(doc.id, result.trim()));
        }
      case 'export':
        await _exportSnapshot(doc);
      case 'cover':
        await _customizeCover(doc);
      case 'move':
        final folder = await _pickFolderDialog();
        if (folder == null) return;
        await _guard(() => workspace.moveDocument(doc.id, folder.isEmpty ? null : folder));
      case 'trash':
        if (await _confirm(l10n.moveToTrash, l10n.moveToTrashBody(1))) {
          await _guard(() => workspace.deleteDocument(doc.id));
        }
      case 'restore':
        await _guard(() => workspace.restoreDocument(doc.id));
      case 'purge':
        if (await _confirm(l10n.deleteForever, l10n.deleteForeverBody)) {
          await _guard(() => workspace.purgeDocument(doc.id));
        }
    }
  }

  Future<void> _exportSnapshot(DocumentSummary doc) async {
    final l10n = context.l10n;
    final title = truncateUtf8(
      sanitizeFileTitle(doc.title, fallback: l10n.untitled),
      200,
    );
    await _guard(() async {
      final destination = await chooseExportDestination(
        suggestedName: '$title.meowo',
        mime: 'application/octet-stream',
      );
      if (destination == null) return;
      var committed = false;
      try {
        if (!mounted) return;
        final exists = destination.exists;
        if (exists) {
          final overwrite = await showConfirmDialog(
            context,
            title: l10n.exportOverwriteTitle,
            content: SelectableText(l10n.exportOverwriteBody(destination.filePath)),
            confirmLabel: l10n.replace,
            destructive: false,
          );
          if (!overwrite) return;
        }
        await workspace.exportDocument(doc.id, destination.filePath, overwrite: exists);
        await commitExportDestination(destination);
        committed = true;
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.exportMeowoSuccess(destination.userVisiblePath))),
        );
      } finally {
        if (!committed) await discardExportDestination(destination);
      }
    });
  }

  Future<void> _bulkFavorite(bool favorite) async {
    final ids = _selectedDocuments.map((doc) => doc.id).toList();
    final ok = await _tryAction(() => workspace.bulkFavorite(ids, favorite));
    if (ok && mounted) _clearSelection();
  }

  Future<void> _bulkMove() async {
    final folder = await _pickFolderDialog();
    if (folder == null || !mounted) return;
    final ids = _selectedDocuments.map((doc) => doc.id).toList();
    final ok = await _tryAction(() => workspace.bulkMove(ids, folder.isEmpty ? null : folder));
    if (ok && mounted) _clearSelection();
  }

  Future<void> _bulkTrash() async {
    final l10n = context.l10n;
    final count = _selectedDocuments.length;
    if (count == 0) return;
    if (!await _confirm(l10n.moveToTrash, l10n.moveToTrashBody(count))) return;
    final ids = _selectedDocuments.map((doc) => doc.id).toList();
    final ok = await _tryAction(() => workspace.bulkTrash(ids));
    if (ok && mounted) _clearSelection();
  }

  Future<void> _bulkRestore() async {
    final ids = _selectedDocuments.map((doc) => doc.id).toList();
    final ok = await _tryAction(() => workspace.bulkRestore(ids));
    if (ok && mounted) _clearSelection();
  }

  Future<void> _bulkPurge() async {
    final l10n = context.l10n;
    final count = _selectedDocuments.length;
    if (count == 0) return;
    if (!await _confirm(l10n.deleteForever, l10n.deleteForeverBody)) return;
    final ids = _selectedDocuments.map((doc) => doc.id).toList();
    final ok = await _tryAction(() => workspace.bulkPurge(ids));
    if (ok && mounted) _clearSelection();
  }

  Future<void> _emptyTrash() async {
    final l10n = context.l10n;
    // The native empty-trash operation clears every trashed document,
    // independent of the active search filter. Count the same scope so the
    // confirmation matches what will actually be deleted.
    final allTrash = await workspace.repository.listDocumentsAsync(trash: true);
    if (!mounted) return;
    if (allTrash.isEmpty) return;
    if (!await _confirm(l10n.emptyTrash, l10n.emptyTrashBody(allTrash.length))) return;
    final ok = await _tryAction(workspace.emptyTrash);
    if (ok && mounted) _clearSelection();
  }

  // ---------------------------------------------------------------------------
  // Create / import
  // ---------------------------------------------------------------------------

  Future<void> _createDialog(DocumentKind kind) async {
    if (workspace.readOnly) return;
    final l10n = context.l10n;
    final isPhone = MediaQuery.sizeOf(context).width < 600;
    final spec = isPhone
        ? await showMeowoAdaptiveSheet<_NewDocumentSpec>(
            context: context,
            initialChildSize: kind == DocumentKind.paged
                ? 0.84
                : (kind == DocumentKind.outline ? 0.48 : 0.72),
            minChildSize: 0.36,
            maxChildSize: 0.94,
            builder: (sheetContext, scrollController) => _CreateDocumentDialog(
              kind: kind,
              scrollController: scrollController,
            ),
          )
        : await showMeowoDialog<_NewDocumentSpec>(
            context: context,
            builder: (context) => _CreateDocumentDialog(kind: kind),
          );
    if (spec == null || !mounted) return;
    await _guard(() async {
      await workspace.createDocument(
        title: spec.title.isEmpty
            ? switch (kind) {
                DocumentKind.paged => l10n.documentTitleDefaultPaged,
                DocumentKind.infinite => l10n.documentTitleDefaultInfinite,
                DocumentKind.outline => l10n.documentTitleDefaultOutline,
                DocumentKind.book => l10n.documentTitleDefaultPaged,
              }
            : spec.title,
        kind: kind,
        paperPreset: spec.preset,
        landscape: spec.landscape,
        background: spec.background,
        folderId: workspace.selectedFolderId,
      );
    });
  }

  Future<void> _importMarkdownFolder() async {
    if (workspace.readOnly || workspace.importing) return;
    final dir = await getDirectoryPath();
    if (dir == null || !mounted) return;
    await _guard(() async {
      workspace.beginImportBatch(ImportKind.markdown);
      try {
        final res = await workspace.repository.importOutlineMarkdownTreeAsync(
          dir,
          folderId: workspace.selectedFolderId,
        );
        await workspace.refresh(
          reloadFolders: false,
          reloadReadingProgress: false,
        );
        if (!mounted) return;
        await workspace.openDocument(res.document.id);
      } finally {
        workspace.endImportBatch();
      }
    });
  }

  Future<void> _pickAndImport(ImportKind kind) async {
    if (workspace.readOnly || workspace.importing) return;
    final l10n = context.l10n;
    final mimeTypes = switch (kind) {
      ImportKind.pdf => const ['application/pdf'],
      ImportKind.epub => const ['application/epub+zip'],
      ImportKind.markdown => const ['text/markdown', 'text/plain'],
      ImportKind.meowo => const ['application/octet-stream'],
    };
    final extensions = switch (kind) {
      ImportKind.pdf => const ['pdf'],
      ImportKind.epub => const ['epub'],
      ImportKind.markdown => const ['md', 'markdown'],
      ImportKind.meowo => const ['meowo'],
    };
    final supportsBatch = kind == ImportKind.pdf || kind == ImportKind.epub;
    var pickedFiles = <PickedFile>[];
    try {
      if (supportsBatch) {
        pickedFiles = await pickFilesForImport(
          mimeTypes: mimeTypes,
          extensions: extensions,
        );
      } else {
        final single = await pickFileForImport(
          mimeTypes: mimeTypes,
          extensions: extensions,
        );
        if (single != null) pickedFiles = [single];
      }
      if (pickedFiles.isEmpty || !mounted) return;
      final isBatch = pickedFiles.length > 1;
      if (isBatch) workspace.beginImportBatch(kind);
      var succeeded = 0;
      var failed = 0;
      for (final picked in pickedFiles) {
        if (!mounted) break;
        final inputPath = picked.path;
        var password = '';
        var skip = false;
        if (supportsBatch) {
          ProbeInfo? probe;
          try {
            while (mounted) {
              try {
                probe = await workspace.probeBook(inputPath, password: password);
                break;
              } on MeowoException catch (error) {
                if (error.code == 'book_password_required' ||
                    error.code == 'book_password_invalid') {
                  final input = await _passwordDialog(
                    error: error.code == 'book_password_invalid'
                        ? l10n.passwordInvalid
                        : null,
                  );
                  if (input == null) {
                    skip = true;
                    break;
                  }
                  password = input;
                  continue;
                }
                rethrow;
              }
            }
          } catch (error) {
            if (!isBatch) rethrow;
            failed++;
            continue;
          }
          if (skip || probe == null || !mounted) {
            if (!isBatch) return;
            continue;
          }
          final pageCount = probe.pageCount;
          if (pageCount > 500) {
            final proceed = await showMeowoDialog<bool>(
              context: context,
              builder: (dialogContext) => AlertDialog(
                title: Text(l10n.importManyPagesTitle),
                content: Text(l10n.importManyPagesBody(pageCount)),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext, false),
                    child: Text(l10n.cancel),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(dialogContext, true),
                    child: Text(l10n.importContinue),
                  ),
                ],
              ),
            );
            if (proceed != true || !mounted) {
              if (!isBatch) return;
              continue;
            }
          }
        }
        if (isBatch) {
          try {
            await workspace.importFile(
              kind: kind,
              path: inputPath,
              password: password,
              openAfterImport: false,
            );
            succeeded++;
          } catch (_) {
            failed++;
          }
        } else {
          await _guard(() async {
            await workspace.importFile(
              kind: kind,
              path: inputPath,
              password: password,
              openAfterImport: true,
            );
          });
        }
      }
      if (isBatch && mounted && (succeeded > 0 || failed > 0)) {
        final message = failed == 0
            ? l10n.importBatchSuccess(succeeded)
            : l10n.importBatchPartial(
                succeeded,
                succeeded + failed,
                failed,
              );
        showPlainSnackBar(context, message);
      }
    } finally {
      workspace.endImportBatch();
      for (final file in pickedFiles) {
        await discardPickedFile(file);
      }
    }
  }

  Future<String?> _passwordDialog({String? error}) {
    final l10n = context.l10n;
    return showTextInputDialog(
      context,
      title: l10n.passwordTitle,
      hintText: l10n.passwordHint,
      errorText: error,
      obscureText: true,
      confirmLabel: l10n.open,
    );
  }
}
