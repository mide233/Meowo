import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/workspace_controller.dart';
import '../../core/errors.dart';
import '../../core/models.dart';
import '../../data/export_models.dart';
import '../../l10n/count_text.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../platform/export_target.dart';
import '../../ui/anchored_menu.dart';
import '../../ui/controls.dart';
import '../../ui/error_feedback.dart';
import '../../ui/home_chrome.dart';
import '../../ui/input_dialog.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/text_limits.dart';
import '../../ui/tokens.dart';
import '../editor/page_painter.dart';
import '../editor/study_dialogs.dart';
import 'document_cover_cache.dart';
import 'cover_studio.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.workspace,
    this.topTabsBar,
    this.showPortraitChrome = true,
    this.showWideSidebar = true,
    this.openLocationsSignal,
    this.topContentInset = 0.0,
    this.topHeaderCollapseOffset,
    this.bottomContentInset = 0.0,
  });

  final WorkspaceController workspace;
  final Widget? topTabsBar;
  final bool showPortraitChrome;
  final bool showWideSidebar;
  final Listenable? openLocationsSignal;
  final double topContentInset;
  final ValueListenable<double>? topHeaderCollapseOffset;
  final double bottomContentInset;

  @override
  State<LibraryScreen> createState() => LibraryScreenState();
}

final ValueNotifier<double> _kZeroLibHeaderCollapse = ValueNotifier<double>(0.0);

class LibraryScreenState extends State<LibraryScreen> {
  final _search = TextEditingController();
  Timer? _debounce;
  bool _selecting = false;
  bool _listView = false;
  final Set<String> _selected = {};
  late DocumentCoverCache _coverCache;
  final Map<String, ({String? raw, DocumentCoverTheme? theme})> _customCovers =
      {};
  int _lastWorkspaceEpoch = -1;
  String? _lastLoadedDestKey;
  int _lastLoadedDestOrdinal = 0;
  int _destDirection = 1;
  bool _lastListView = false;
  DateTime? _destEntranceCutoff;
  double _portraitPinnedHeaderHeight = 52.0;

  WorkspaceController get workspace => widget.workspace;

  bool handleBack() {
    if (_selecting) {
      setState(() {
        _selecting = false;
        _selected.clear();
      });
      return true;
    }
    return false;
  }

  String get _loadedDestKey =>
      '${workspace.loadedFilter.name}:${workspace.loadedFolderId ?? ''}';

  int _destinationOrdinal(LibraryFilter filter, String? folderId) {
    if (folderId != null) {
      final flat = LibraryLocationList._flatten(workspace.folders, null, 0);
      for (var i = 0; i < flat.length; i++) {
        if (flat[i].folder.id == folderId) return 3 + i;
      }
      return 3;
    }
    return switch (filter) {
      LibraryFilter.all => 0,
      LibraryFilter.favorites => 1,
      LibraryFilter.trash => 2,
    };
  }

  void _syncDestinationMotion() {
    final key = _loadedDestKey;
    final ordinal = _destinationOrdinal(
      workspace.loadedFilter,
      workspace.loadedFolderId,
    );
    if (_lastLoadedDestKey == null) {
      _lastLoadedDestKey = key;
      _lastLoadedDestOrdinal = ordinal;
      _destDirection = 1;
      _lastListView = _listView;
      _destEntranceCutoff = DateTime.now().add(const Duration(milliseconds: 280));
      return;
    }
    if (key != _lastLoadedDestKey) {
      _destDirection = ordinal >= _lastLoadedDestOrdinal ? 1 : -1;
      _lastLoadedDestKey = key;
      _lastLoadedDestOrdinal = ordinal;
      _lastListView = _listView;
      _destEntranceCutoff = DateTime.now().add(const Duration(milliseconds: 280));
    } else if (_listView != _lastListView) {
      // Neutral fade-through for Grid <-> List layout swaps on the same page.
      _destDirection = 0;
      _lastListView = _listView;
      _destEntranceCutoff = DateTime.now().add(const Duration(milliseconds: 280));
    }
  }

  @override
  void initState() {
    super.initState();
    _search.text = workspace.query;
    _lastWorkspaceEpoch = workspace.workspaceEpoch;
    _coverCache = DocumentCoverCache(repository: workspace.repository);
    widget.openLocationsSignal?.addListener(_onExternalOpenLocations);
  }

  void _onExternalOpenLocations() {
    if (mounted) unawaited(_openLocationsSheet());
  }

  @override
  void didUpdateWidget(covariant LibraryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.openLocationsSignal != widget.openLocationsSignal) {
      oldWidget.openLocationsSignal?.removeListener(_onExternalOpenLocations);
      widget.openLocationsSignal?.addListener(_onExternalOpenLocations);
    }
    if (oldWidget.workspace.repository != workspace.repository) {
      _lastWorkspaceEpoch = workspace.workspaceEpoch;
      final oldCache = _coverCache;
      _coverCache = DocumentCoverCache(repository: workspace.repository);
      _customCovers.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) => oldCache.dispose());
    } else if (_lastWorkspaceEpoch != workspace.workspaceEpoch) {
      _lastWorkspaceEpoch = workspace.workspaceEpoch;
      _coverCache.reset();
      _customCovers.clear();
    }
  }

  @override
  void dispose() {
    widget.openLocationsSignal?.removeListener(_onExternalOpenLocations);
    _coverCache.dispose();
    _search.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  void _clearSelection() {
    if (!_selecting && _selected.isEmpty) return;
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  void _startSelection([String? id]) {
    setState(() {
      _selecting = true;
      _selected.clear();
      if (id != null) _selected.add(id);
    });
  }

  void _toggleSelection(String id) {
    setState(() {
      if (!_selected.add(id)) _selected.remove(id);
      if (_selected.isEmpty) _selecting = false;
    });
  }

  void _selectAll() {
    setState(() {
      _selected
        ..clear()
        ..addAll(workspace.documents.map((doc) => doc.id));
    });
  }

  List<DocumentSummary> get _selectedDocuments => [
    for (final doc in workspace.documents)
      if (_selected.contains(doc.id)) doc,
  ];

  void _showErrorSnack(Object error) {
    if (!mounted) return;
    final l10n = context.l10n;
    showErrorSnackBar(context, describeError(l10n, error));
  }

  Future<void> _guard(Future<void> Function() action) async {
    await _tryAction(action);
  }

  Future<bool> _tryAction(Future<void> Function() action) async {
    try {
      await action();
      return true;
    } catch (error) {
      _showErrorSnack(error);
      return false;
    }
  }

  Future<bool> _confirm(String title, String body) async {
    final l10n = context.l10n;
    final result = await showMeowoDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () {
              if (ModalRoute.of(dialogContext)?.isCurrent ?? false) {
                Navigator.pop(dialogContext, false);
              }
            },
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () {
              if (ModalRoute.of(dialogContext)?.isCurrent ?? false) {
                Navigator.pop(dialogContext, true);
              }
            },
            child: Text(l10n.confirm),
          ),
        ],
      ),
    );
    return result == true;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: workspace.catalogListenable,
      builder: (context, _) {
        if (_lastWorkspaceEpoch != workspace.workspaceEpoch) {
          _lastWorkspaceEpoch = workspace.workspaceEpoch;
          _coverCache.reset();
          _customCovers.clear();
          _selecting = false;
          _selected.clear();
        }
        _syncDestinationMotion();
        final width = MediaQuery.sizeOf(context).width;
        final wide = !widget.showWideSidebar || width >= 900;
        final reduced = MeowoMotion.reduce(context);
        final content = PopScope(
          canPop: !_selecting,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _selecting) handleBack();
          },
          child: Stack(
          children: [
            ExcludeFocus(
              excluding: workspace.importing,
              child: AbsorbPointer(
                absorbing: workspace.importing,
                child: wide ? _wideLayout(context) : _narrowLayout(context),
              ),
            ),
            AnimatedSwitcher(
              duration: reduced ? Duration.zero : MeowoMotion.enterFast,
              reverseDuration: reduced ? Duration.zero : MeowoMotion.exitFast,
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: workspace.importing
                  ? _ImportOverlay(
                      key: const ValueKey('library-import-overlay'),
                      workspace: workspace,
                    )
                  : const SizedBox.shrink(
                      key: ValueKey('library-import-idle'),
                    ),
            ),
          ],
          ),
        );
        return content;
      },
    );
  }

  Widget _wideLayout(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mainColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MeowoReveal(
          visible: widget.topTabsBar != null,
          slideOffset: const Offset(0, -0.25),
          alignment: Alignment.topCenter,
          enterDuration: Duration.zero,
          child: widget.topTabsBar ?? const SizedBox.shrink(),
        ),
        Expanded(child: _buildMain(context, wide: true)),
      ],
    );
    if (!widget.showWideSidebar) {
      return mainColumn;
    }
    return Row(
      children: [
        Material(
          color: MeowoSurface.chromeColor(scheme),
          child: Container(
            width: 252,
            decoration: BoxDecoration(
              border: Border(
                right: BorderSide(
                  color: MeowoSurface.dividerColor(scheme),
                  width: 0.8,
                ),
              ),
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 20, 14, 12),
                  child: Row(
                    children: [
                      const MeowoLogo(),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          context.l10n.appTitle,
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(fontWeight: FontWeight.w700),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: LibraryLocationList(
                    workspace: workspace,
                    onChanged: _clearSelection,
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                  child: ListTile(
                    shape: MeowoSurface.superellipse(12),
                    leading: const Icon(Icons.settings_outlined),
                    title: Text(context.l10n.settings),
                    dense: true,
                    onTap: _showSettings,
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(child: mainColumn),
      ],
    );
  }

  Widget _narrowLayout(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: MeowoSurface.pageColor(scheme),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeowoReveal(
            visible: widget.topTabsBar != null,
            slideOffset: const Offset(0, -0.25),
            alignment: Alignment.topCenter,
            enterDuration: Duration.zero,
            child: widget.topTabsBar ?? const SizedBox.shrink(),
          ),
          Expanded(child: _buildMain(context, wide: false)),
        ],
      ),
    );
  }

  /// FlClash-style adaptive sheet replacing the portrait sidebar/drawer so
  /// users can switch between All / Favorites / Trash and manage folders cleanly.
  Future<void> _openLocationsSheet() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await showMeowoAdaptiveSheet<void>(
      context: context,
      initialChildSize: 0.62,
      minChildSize: 0.38,
      maxChildSize: 0.88,
      maxDialogHeight: 540,
      builder: (sheetContext, scrollController) => ListenableBuilder(
        listenable: workspace.catalogListenable,
        builder: (context, _) {
          final l10n = context.l10n;
          final scheme = Theme.of(context).colorScheme;
          return Column(
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: MeowoControl.inspectorHeaderHeight,
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 8, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.folders,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (!workspace.readOnly)
                        TextButton.icon(
                          key: const ValueKey('library-sheet-new-folder'),
                          onPressed: () {
                            Navigator.of(sheetContext).pop();
                            unawaited(
                              LibraryLocationList._showFolderDialog(
                                this.context,
                                workspace,
                                parentId: null,
                                existing: null,
                              ),
                            );
                          },
                          icon: const Icon(
                            Icons.create_new_folder_outlined,
                            size: MeowoIconSize.sm,
                          ),
                          label: Text(l10n.newFolder),
                        ),
                      IconButton(
                        tooltip: l10n.close,
                        constraints: MeowoControl.toolbarIconConstraints,
                        icon: const Icon(Icons.close, size: MeowoIconSize.md),
                        onPressed: () => Navigator.of(sheetContext).pop(),
                      ),
                    ],
                  ),
                ),
              ),
              Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
              Expanded(
                child: LibraryLocationList(
                  workspace: workspace,
                  scrollController: scrollController,
                  showCreateButton: false,
                  onChanged: () {
                    _clearSelection();
                    Navigator.of(sheetContext).pop();
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildReadOnlyBanner(BuildContext context, AppLocalizations l10n, ColorScheme scheme) {
    return Material(
      color: scheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Icon(Icons.lock_outline, size: 16, color: scheme.onTertiaryContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                l10n.readOnlySessionBody,
                style: TextStyle(fontSize: 12, color: scheme.onTertiaryContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }

  double _paneHPad(BuildContext context, {required bool wide}) {
    if (!wide) return 14;
    return MediaQuery.sizeOf(context).width < 960 ? 16 : 28;
  }

  Widget _buildTrashAction(BuildContext context, {required bool wide}) {
    final l10n = context.l10n;
    if (workspace.loadedFilter != LibraryFilter.trash ||
        _selecting ||
        workspace.readOnly ||
        workspace.documents.isEmpty) {
      return const SizedBox.shrink();
    }
    final hPad = _paneHPad(context, wide: wide);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(hPad, 2, hPad, 0),
      child: Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: scheme.error),
          onPressed: () => _guard(_emptyTrash),
          icon: const Icon(Icons.delete_sweep_outlined, size: 18),
          label: Text(l10n.emptyTrash),
        ),
      ),
    );
  }

  Widget _buildSelectionSection(BuildContext context, {required bool wide}) {
    if (!_selecting) return const SizedBox.shrink();
    final hPad = _paneHPad(context, wide: wide);
    return Padding(
      padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 0),
      child: _selectionBar(context),
    );
  }

  Widget _buildErrorBanner(BuildContext context, {required bool wide}) {
    if (workspace.error == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final hPad = _paneHPad(context, wide: wide);
    return Padding(
      padding: EdgeInsets.fromLTRB(hPad, 10, hPad, 0),
      child: Material(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l10n.errorGeneric,
                  style: TextStyle(color: scheme.onErrorContainer),
                ),
              ),
              TextButton(
                onPressed: () => _guard(
                  () => workspace.refresh(awaitReadingProgress: false),
                ),
                child: Text(l10n.retry),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyStateContent(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final searching = workspace.query.trim().isNotEmpty;
    final trash = workspace.loadedFilter == LibraryFilter.trash;
    final favorites = workspace.loadedFilter == LibraryFilter.favorites;
    final inFolder = workspace.loadedFolderId != null;
    final title = searching
        ? l10n.noSearchResults
        : (trash
              ? l10n.noTrash
              : (favorites ? l10n.noFavorites : l10n.noDocuments));
    final body = searching
        ? l10n.noSearchResultsBody
        : (trash
              ? l10n.noTrashBody
              : (favorites ? l10n.noFavoritesBody : l10n.noDocumentsBody));
    final icon = searching
        ? Icons.search_off_rounded
        : (trash
              ? Icons.delete_outline
              : (favorites
                    ? Icons.star_outline
                    : (inFolder
                          ? Icons.folder_open_outlined
                          : Icons.auto_stories_outlined)));
    return _LibraryEmptyEntrance(
      direction: _destDirection,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 60, color: scheme.outline),
          const SizedBox(height: 14),
          Text(title, style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
          const SizedBox(height: 6),
          Text(
            body,
            textAlign: TextAlign.center,
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          if (!searching && favorites && !_selecting) ...[
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: () {
                _clearSelection();
                unawaited(_guard(() => workspace.setFilter(LibraryFilter.all)));
              },
              icon: const Icon(Icons.auto_stories_outlined, size: 18),
              label: Text(l10n.allDocuments),
            ),
          ] else if (!searching && !trash && !workspace.readOnly && !_selecting) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => _createDialog(DocumentKind.paged),
              icon: const Icon(Icons.note_add_outlined),
              label: Text(l10n.newPaged),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFolderHeaderBar(BuildContext context, {bool wide = true}) {
    final folder = workspace.folderById(workspace.loadedFolderId);
    if (folder == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final ancestors = workspace.folderAncestors(folder.id);
    final depth = ancestors.length;
    final hPad = _paneHPad(context, wide: wide);
    return Padding(
      key: const ValueKey('folder-header-bar'),
      padding: wide
          ? EdgeInsets.fromLTRB(hPad, 0, hPad, 8)
          : const EdgeInsets.fromLTRB(14, 4, 14, 4),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () {
              _clearSelection();
              unawaited(_guard(() => workspace.setFilter(LibraryFilter.all)));
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Text(
                l10n.allDocuments,
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.primary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
          for (var i = 0; i < ancestors.length; i++) ...[
            Icon(Icons.chevron_right, size: 15, color: scheme.outline),
            if (i < ancestors.length - 1)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () {
                  _clearSelection();
                  unawaited(_guard(() => workspace.setFolder(ancestors[i].id)));
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  child: Text(
                    ancestors[i].name,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.primary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                child: Text(
                  ancestors[i].name,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
          if (!workspace.readOnly) ...[
            const SizedBox(width: 8),
            if (depth < 3)
              ActionChip(
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                avatar: const Icon(Icons.create_new_folder_outlined, size: 15),
                label: Text(l10n.newFolder, style: const TextStyle(fontSize: 12)),
                onPressed: () => LibraryLocationList._showFolderDialog(
                  context,
                  workspace,
                  parentId: folder.id,
                  existing: null,
                ),
              ),
            ActionChip(
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              avatar: const Icon(Icons.drive_file_rename_outline, size: 15),
              label: Text(l10n.rename, style: const TextStyle(fontSize: 12)),
              onPressed: () => LibraryLocationList._showFolderDialog(
                context,
                workspace,
                parentId: null,
                existing: folder,
              ),
            ),
            ActionChip(
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              avatar: const Icon(Icons.delete_outline, size: 15),
              label: Text(l10n.delete, style: const TextStyle(fontSize: 12)),
              onPressed: () async {
                final ok = await _confirm(
                  l10n.deleteFolder,
                  l10n.deleteFolderBody,
                );
                if (!ok || !mounted) return;
                await _guard(() => workspace.deleteFolder(folder.id));
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMain(BuildContext context, {required bool wide}) {
    if (!wide) return _buildNarrowMain(context);
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final title = _currentLocationTitle(context);
    final count = workspace.documents.length;
    final destKey = _loadedDestKey;
    final compactWide = MediaQuery.sizeOf(context).width < 960;
    final hPad = _paneHPad(context, wide: wide);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (workspace.readOnly) _buildReadOnlyBanner(context, l10n, scheme),
        Padding(
          padding: EdgeInsets.fromLTRB(
            hPad,
            compactWide ? 12 : 22,
            hPad,
            compactWide ? 6 : 10,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: _LibraryHeaderAxisSwitcher(
                  valueKey: 'wide-hdr-$destKey-$title',
                  direction: _destDirection,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        docCountText(l10n, count),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(
                width: compactWide ? 184 : 248,
                child: _searchField(context),
              ),
              const SizedBox(width: 8),
              _organizeMenuButton(context),
              if (!workspace.readOnly &&
                  workspace.loadedFilter != LibraryFilter.trash) ...[
                const SizedBox(width: 8),
                _newButton(context, compact: compactWide),
              ],
            ],
          ),
        ),
        MeowoReveal(
          visible: _selecting,
          slideOffset: const Offset(0, -0.15),
          alignment: Alignment.topCenter,
          child: _selecting
              ? _buildSelectionSection(context, wide: true)
              : const SizedBox.shrink(),
        ),
        MeowoReveal(
          visible: workspace.error != null,
          slideOffset: const Offset(0, -0.15),
          alignment: Alignment.topCenter,
          child: workspace.error != null
              ? _buildErrorBanner(context, wide: true)
              : const SizedBox.shrink(),
        ),
        const SizedBox(height: 6),
        Expanded(child: _buildList(context, wide: true)),
      ],
    );
  }

  Widget _buildNarrowMain(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final count = workspace.documents.length;
    final title = _currentLocationTitle(context);
    final destKey = _loadedDestKey;
    final docs = workspace.documents;

    final usePortraitOverlayHeader =
        !widget.showPortraitChrome && widget.topContentInset > 0;
    final pinnedHeaderWidgets = <Widget>[
      if (workspace.loadedFolderId != null && !_selecting)
        _buildFolderHeaderBar(context, wide: false),
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: MeowoPressScale(
                  child: Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(MeowoRadius.sm),
                    child: InkWell(
                      key: const ValueKey('library-heading-selector'),
                      borderRadius: BorderRadius.circular(MeowoRadius.sm),
                      onTap: _openLocationsSheet,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 3,
                        ),
                        child: _LibraryHeaderAxisSwitcher(
                          valueKey: 'narrow-hdr-$destKey-$title',
                          direction: _destDirection,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  '$title · ${docCountText(l10n, count)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: MeowoType.labelStyle(
                                    scheme.onSurface,
                                    weight: FontWeight.w600,
                                    tabularFigures: true,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 2),
                              Icon(
                                Icons.keyboard_arrow_down_rounded,
                                size: MeowoIconSize.sm,
                                color: scheme.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            _sortButton(context),
            _viewToggleButton(context),
            _selectButton(context),
            if (!workspace.readOnly &&
                workspace.loadedFilter != LibraryFilter.trash) ...[
              const SizedBox(width: 4),
              _newButton(context, compact: true),
              const SizedBox(width: 4),
              _importButton(context, compact: true),
            ],
          ],
        ),
      ),
      MeowoReveal(
        visible:
            workspace.loadedFilter == LibraryFilter.trash &&
            !_selecting &&
            !workspace.readOnly &&
            docs.isNotEmpty,
        slideOffset: const Offset(0, -0.12),
        alignment: Alignment.topCenter,
        child: _buildTrashAction(context, wide: false),
      ),
      MeowoReveal(
        visible: _selecting,
        slideOffset: const Offset(0, -0.12),
        alignment: Alignment.topCenter,
        child: _buildSelectionSection(context, wide: false),
      ),
      MeowoReveal(
        visible: workspace.error != null,
        slideOffset: const Offset(0, -0.12),
        alignment: Alignment.topCenter,
        child: _buildErrorBanner(context, wide: false),
      ),
    ];

    final destinationSlivers = <Widget>[
      if (usePortraitOverlayHeader)
        SliverToBoxAdapter(
          child: SizedBox(
            height: widget.topContentInset + _portraitPinnedHeaderHeight + 4.0,
          ),
        )
      else ...[
        if (widget.topContentInset > 0)
          SliverToBoxAdapter(child: SizedBox(height: widget.topContentInset)),
        for (final w in pinnedHeaderWidgets) SliverToBoxAdapter(child: w),
        const SliverToBoxAdapter(child: SizedBox(height: 8)),
      ],
    ];

    Widget scrollBody;
    if (workspace.loading && docs.isEmpty && !workspace.catalogInitialized) {
      scrollBody = CustomScrollView(
        key: const ValueKey('narrow-loading'),
        slivers: [
          ...destinationSlivers,
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.only(bottom: widget.bottomContentInset),
              child: const Center(child: CircularProgressIndicator()),
            ),
          ),
        ],
      );
    } else if (docs.isEmpty) {
      scrollBody = CustomScrollView(
        key: ValueKey('narrow-empty-$destKey'),
        slivers: [
          ...destinationSlivers,
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                24,
                24,
                24,
                24 + widget.bottomContentInset,
              ),
              child: _buildEmptyStateContent(context),
            ),
          ),
        ],
      );
    } else {
      scrollBody = LayoutBuilder(
        key: ValueKey('narrow-dest-$destKey-$_listView'),
        builder: (context, constraints) {
          final availW = constraints.maxWidth - 28;
          final delegate = _gridDelegate(context, availableWidth: availW);
          return CustomScrollView(
            slivers: [
              ...destinationSlivers,
              if (_listView)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    14,
                    4,
                    14,
                    28 + widget.bottomContentInset,
                  ),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) => Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _wrapCardEntrance(
                          index: index,
                          child: _buildDocumentCard(
                            context,
                            docs[index],
                            compactRow: true,
                          ),
                        ),
                      ),
                      childCount: docs.length,
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    14,
                    4,
                    14,
                    28 + widget.bottomContentInset,
                  ),
                  sliver: SliverGrid(
                    gridDelegate: delegate,
                    delegate: SliverChildBuilderDelegate(
                      (context, index) => _wrapCardEntrance(
                        index: index,
                        child: _buildDocumentCard(context, docs[index]),
                      ),
                      childCount: docs.length,
                    ),
                  ),
                ),
            ],
          );
        },
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showPortraitChrome) ...[
          if (workspace.readOnly) _buildReadOnlyBanner(context, l10n, scheme),
          MeowoHomeTopBar(
            workspace: workspace,
            trailingActions: [
              IconButton(
                key: const ValueKey('library-locations-sheet-btn'),
                tooltip: l10n.folders,
                visualDensity: VisualDensity.compact,
                constraints: MeowoControl.toolbarIconConstraints,
                padding: EdgeInsets.zero,
                onPressed: _openLocationsSheet,
                icon: const Icon(
                  Icons.folder_outlined,
                  size: MeowoIconSize.md,
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 4),
            child: _searchField(context),
          ),
        ],
        Expanded(
          child: usePortraitOverlayHeader
              ? Stack(
                  fit: StackFit.expand,
                  children: [
                    _LibraryDestinationSwitcher(
                      direction: _destDirection,
                      child: scrollBody,
                    ),
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: ValueListenableBuilder<double>(
                        valueListenable:
                            widget.topHeaderCollapseOffset ??
                            _kZeroLibHeaderCollapse,
                        child: MeowoHeightReporter(
                          onHeightChanged: (h) {
                            if (!mounted ||
                                (h - _portraitPinnedHeaderHeight).abs() <=
                                    0.5) {
                              return;
                            }
                            setState(() => _portraitPinnedHeaderHeight = h);
                          },
                          child: ColoredBox(
                            color: MeowoSurface.pageColor(scheme),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: pinnedHeaderWidgets,
                            ),
                          ),
                        ),
                        builder: (context, collapsePx, child) {
                          final dy = (widget.topContentInset - collapsePx)
                              .clamp(0.0, widget.topContentInset);
                          return Transform.translate(
                            offset: Offset(0, dy),
                            child: child,
                          );
                        },
                      ),
                    ),
                  ],
                )
              : _LibraryDestinationSwitcher(
                  direction: _destDirection,
                  child: scrollBody,
                ),
        ),
      ],
    );
  }

  SliverGridDelegateWithFixedCrossAxisCount _gridDelegate(
    BuildContext context, {
    required double availableWidth,
  }) {
    final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 2.5);
    final snippetsActive = workspace.snippetsActive;
    // Flagship MD3 bookshelf: 2 vertical cover columns on standard phones
    // (dropping to 1 column at large accessibility text scales or when search
    // snippets need full width), scaling cleanly up to 5 columns on tablets/desktop.
    final int columns;
    if (availableWidth >= 1120) {
      columns = 5;
    } else if (availableWidth >= 840) {
      columns = 4;
    } else if (availableWidth >= 560) {
      columns = 3;
    } else if (availableWidth >= 320 && textScale < 1.65 && !snippetsActive) {
      columns = 2;
    } else {
      columns = 1;
    }
    final snippetExtent = snippetsActive ? 38.0 * textScale + 12.0 : 0.0;
    final baseExtent = columns == 1 ? 210.0 : 254.0;
    final cardExtent = baseExtent + (textScale - 1.0) * 112.0 + snippetExtent;
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
      mainAxisExtent: cardExtent,
    );
  }

  DocumentSearchSnippet? _visibleSnippetFor(DocumentSummary document) {
    if (!workspace.snippetsActive) return null;
    final title = document.title.trim();
    for (final snippet in document.snippets) {
      if (snippet.match.isEmpty) continue;
      final text = snippet.text;
      if (text.trim().isEmpty) continue;
      if (text.trim() == title) continue;
      return snippet;
    }
    return null;
  }

  DocumentCoverTheme? _coverThemeFor(DocumentSummary doc) {
    if (doc.kind == DocumentKind.book) return null;
    if (_customCovers.length > 256) {
      final liveIds = workspace.documents.map((d) => d.id).toSet();
      _customCovers.removeWhere((id, _) => !liveIds.contains(id));
    }
    final raw = workspace.coverSettingFor(doc.id);
    final cached = _customCovers[doc.id];
    if (cached != null && cached.raw == raw) return cached.theme;
    final parsed = DocumentCoverTheme.decode(raw);
    _customCovers[doc.id] = (raw: raw, theme: parsed);
    return parsed;
  }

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
      setState(() {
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
      onPressed: () => setState(() => _listView = !_listView),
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
    // Only animate initial cards during the destination entrance window; once
    // settled, scrolling back up past row 4 never replays fade/slide FBOs.
    if (index >= 8) return child;
    final cutoff = _destEntranceCutoff;
    if (cutoff != null && DateTime.now().isAfter(cutoff)) return child;
    return _LibraryCardEntrance(
      index: index,
      direction: _destDirection,
      child: child,
    );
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
      final hPad = _paneHPad(context, wide: wide);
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
      final hPad = _paneHPad(context, wide: wide);
      content = LayoutBuilder(
        key: viewKey,
        builder: (context, constraints) {
          final delegate = _gridDelegate(
            context,
            availableWidth: constraints.maxWidth - (hPad * 2),
          );
          return GridView.builder(
            padding: EdgeInsets.fromLTRB(
              hPad,
              6 + widget.topContentInset,
              hPad,
              28 + widget.bottomContentInset,
            ),
            gridDelegate: delegate,
            itemCount: workspace.documents.length,
            itemBuilder: (context, index) => _wrapCardEntrance(
              index: index,
              child: _buildDocumentCard(context, workspace.documents[index]),
            ),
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
      clearTooltip: l10n.clearSelection,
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
    final reduced = MeowoMotion.reduce(context);
    final l10n = context.l10n;
    return AnimatedSize(
      duration: reduced ? Duration.zero : MeowoMotion.enterFast,
      reverseDuration: reduced ? Duration.zero : MeowoMotion.exitFast,
      curve: MeowoMotion.standard,
      alignment: AlignmentDirectional.centerEnd,
      child: AnimatedSwitcher(
        duration: reduced ? Duration.zero : MeowoMotion.enterFast,
        reverseDuration: reduced ? Duration.zero : MeowoMotion.exitFast,
        switchInCurve: MeowoMotion.standard,
        switchOutCurve: MeowoMotion.exit,
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.88, end: 1.0).animate(anim),
            child: child,
          ),
        ),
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
      ),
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
            setState(() => _listView = !_listView);
          case 'select':
            setState(() {
              _selecting = !_selecting;
              if (!_selecting) _selected.clear();
            });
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
          case 'import_pdf':
            unawaited(_guard(() => _pickAndImport(ImportKind.pdf)));
          case 'import_epub':
            unawaited(_guard(() => _pickAndImport(ImportKind.epub)));
          case 'import_md':
            unawaited(_guard(() => _pickAndImport(ImportKind.markdown)));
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

  Widget _importButton(BuildContext context, {bool compact = false}) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return MeowoAnchoredMenuButton<ImportKind>(
      tooltip: l10n.importFile,
      enabled: !workspace.readOnly && !workspace.importing,
      constraints: const BoxConstraints(minWidth: 204, maxWidth: 268),
      onSelected: (kind) => _guard(() => _pickAndImport(kind)),
      itemBuilder: (context) => [
        PopupMenuItem(
          value: ImportKind.pdf,
          child: MeowoMenuRow(
            icon: Icons.picture_as_pdf_outlined,
            label: l10n.importPdf,
          ),
        ),
        PopupMenuItem(
          value: ImportKind.epub,
          child: MeowoMenuRow(
            icon: Icons.menu_book_outlined,
            label: l10n.importEpub,
          ),
        ),
        PopupMenuItem(
          value: ImportKind.markdown,
          child: MeowoMenuRow(
            icon: Icons.code,
            label: l10n.importMarkdown,
          ),
        ),
        PopupMenuItem(
          value: ImportKind.meowo,
          child: MeowoMenuRow(
            icon: Icons.inventory_2_outlined,
            label: l10n.importMeowo,
          ),
        ),
      ],
      child: Container(
        height: MeowoControl.compactHeight,
        width: MeowoControl.compactHeight,
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: MeowoSurface.cardColor(scheme),
          shape: MeowoSurface.superellipse(
            MeowoRadius.sm,
            side: BorderSide(
              color: MeowoSurface.dividerColor(scheme),
              width: 0.85,
            ),
          ),
        ),
        child: Icon(
          Icons.file_open_outlined,
          size: MeowoIconSize.sm,
          color: scheme.onSurfaceVariant,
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
                  l10n.selectedCount(_selected.length),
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
                  leading: const Icon(Icons.folder_off_outlined),
                  title: Text(l10n.unclassified),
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
          final overwrite = await showMeowoDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: Text(l10n.exportOverwriteTitle),
              content: SelectableText(l10n.exportOverwriteBody(destination.filePath)),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: Text(l10n.cancel),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: Text(l10n.replace),
                ),
              ],
            ),
          );
          if (overwrite != true) return;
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
            initialChildSize: kind == DocumentKind.paged ? 0.84 : 0.72,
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
            ? (kind == DocumentKind.paged
                  ? l10n.documentTitleDefaultPaged
                  : l10n.documentTitleDefaultInfinite)
            : spec.title,
        kind: kind,
        paperPreset: spec.preset,
        landscape: spec.landscape,
        background: spec.background,
        folderId: workspace.selectedFolderId,
      );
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
      if (isBatch && mounted) {
        final message = failed == 0
            ? l10n.importBatchSuccess(succeeded)
            : l10n.importBatchPartial(
                succeeded,
                succeeded + failed,
                failed,
              );
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(message)));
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
        if (folders.isNotEmpty || showCreateButton) ...[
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
              if (showCreateButton && folders.isNotEmpty)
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
          if (folders.isEmpty)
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
                duration: reduced
                    ? Duration.zero
                    : const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                child: AnimatedContainer(
                  duration: reduced
                      ? Duration.zero
                      : const Duration(milliseconds: 150),
                  curve: Curves.easeOutCubic,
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
    final result = await showMeowoDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.deleteFolder),
        content: Text(l10n.deleteFolderBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(l10n.cancel)),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (result != true) return;
    try {
      await workspace.deleteFolder(folder.id);
    } catch (error) {
      if (!context.mounted) return;
      await showMessageDialog(context, describeError(context.l10n, error));
    }
  }
}

class _DocumentCard extends StatelessWidget {
  const _DocumentCard({
    super.key,
    required this.document,
    required this.coverCache,
    this.customCover,
    this.compactRow = false,
    required this.readingPosition,
    required this.readOnly,
    required this.selectionMode,
    required this.selected,
    this.snippet,
    this.folderName,
    this.onOpenFolder,
    this.onToggleFavorite,
    required this.onTap,
    required this.onLongPress,
    required this.onToggleSelection,
    required this.onMenu,
  });

  final DocumentSummary document;
  final DocumentCoverCache coverCache;
  final DocumentCoverTheme? customCover;
  final bool compactRow;
  final bool heroSpotlight = false;
  final ReadingPosition? readingPosition;
  final bool readOnly;
  final bool selectionMode;
  final bool selected;
  final DocumentSearchSnippet? snippet;
  final String? folderName;
  final VoidCallback? onOpenFolder;
  final VoidCallback? onToggleFavorite;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback onToggleSelection;
  final ValueChanged<String> onMenu;

  Widget _buildFavoriteButton(BuildContext context, {bool compact = false}) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final fav = document.favorite;
    return IconButton(
      key: ValueKey('doc-favorite-${document.id}'),
      tooltip: fav ? l10n.unfavorite : l10n.favorite,
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      constraints: compact
          ? MeowoControl.cardIconConstraints
          : MeowoControl.toolbarIconConstraints,
      onPressed: onToggleFavorite,
      icon: MeowoIconSwap(
        child: Icon(
          fav ? Icons.star : Icons.star_border,
          key: ValueKey(fav),
          size: compact ? MeowoIconSize.sm : MeowoIconSize.md,
          color: fav
              ? scheme.primary
              : scheme.onSurfaceVariant.withValues(alpha: 0.72),
        ),
      ),
    );
  }

  Widget _buildFolderChip(BuildContext context) {
    final name = folderName;
    if (name == null || name.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      key: ValueKey('doc-folder-chip-${document.id}'),
      borderRadius: BorderRadius.circular(MeowoRadius.xs),
      onTap: onOpenFolder,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
        decoration: BoxDecoration(
          color: scheme.secondaryContainer.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(MeowoRadius.xs),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.folder_outlined,
              size: 12,
              color: scheme.onSecondaryContainer,
            ),
            const SizedBox(width: 3),
            Flexible(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeowoType.badgeStyle(scheme.onSecondaryContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String? _distinctFormatBadge() {
    if (document.kind == DocumentKind.book) {
      final fmt = document.bookFormat?.toUpperCase();
      if (fmt == 'PDF' || fmt == 'EPUB') return fmt;
      return null;
    }
    return null;
  }

  Widget _buildMoreMenu(BuildContext context, bool deleted) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return MeowoAnchoredMenuButton<String>(
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      iconSize: MeowoIconSize.sm,
      iconConstraints: MeowoControl.cardIconConstraints,
      tooltip: l10n.more,
      icon: Icon(Icons.more_horiz, color: scheme.onSurfaceVariant),
      constraints: const BoxConstraints(minWidth: 176, maxWidth: 240),
      onSelected: onMenu,
      itemBuilder: (context) => deleted
          ? [
              if (!readOnly) ...[
                PopupMenuItem(value: 'restore', child: Text(l10n.restore)),
                PopupMenuItem(value: 'purge', child: Text(l10n.deleteForever)),
              ],
            ]
          : [
              PopupMenuItem(value: 'open', child: Text(l10n.open)),
              PopupMenuItem(value: 'export', child: Text(l10n.exportSnapshot)),
              if (!readOnly) ...[
                PopupMenuItem(value: 'rename', child: Text(l10n.rename)),
                PopupMenuItem(
                  value: 'favorite',
                  child: Text(document.favorite ? l10n.unfavorite : l10n.favorite),
                ),
                if (document.kind != DocumentKind.book)
                  PopupMenuItem(
                    key: ValueKey('doc-menu-cover-${document.id}'),
                    value: 'cover',
                    child: Text(l10n.coverStudioTitle),
                  ),
                PopupMenuItem(value: 'move', child: Text(l10n.moveToFolder)),
                const PopupMenuDivider(),
                PopupMenuItem(value: 'trash', child: Text(l10n.moveToTrash)),
              ],
            ],
    );
  }

  Widget _buildCoverPreview(
    BuildContext context, {
    required IconData fallbackIcon,
    required bool isMiniature,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final cover = customCover;
    if (cover != null && cover.isCustom) {
      final radius = BorderRadius.circular(isMiniature ? 6 : 8);
      return AspectRatio(
        aspectRatio: isMiniature ? 0.78 : 0.74,
        child: Container(
          key: ValueKey('cover-custom-${document.id}'),
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: scheme.brightness == Brightness.light
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.12),
                      blurRadius: isMiniature ? 5 : 9,
                      offset: Offset(0, isMiniature ? 1.5 : 3),
                    ),
                  ]
                : const [],
          ),
          child: VectorNotebookCover(
            theme: cover,
            title: document.title,
            compact: isMiniature,
          ),
        ),
      );
    }
    coverCache.ensureLoaded(document);
    return ValueListenableBuilder<ui.Image?>(
      valueListenable: coverCache.notifierFor(document.id),
      builder: (context, _, _) {
        final image = coverCache.peek(document);
        final isBook = document.kind == DocumentKind.book;
        final radius = BorderRadius.circular(isMiniature ? 6 : 8);
        final Widget coverWidget;
        final isLightCover = scheme.brightness == Brightness.light;
        final coverShadow = isLightCover
            ? [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: isMiniature ? 0.08 : 0.11,
                  ),
                  blurRadius: isMiniature ? 5 : 9,
                  offset: Offset(0, isMiniature ? 1.5 : 3),
                ),
              ]
            : const <BoxShadow>[];
        if (image != null) {
          coverWidget = Container(
            key: ValueKey('cover-loaded-${document.id}'),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: radius,
              boxShadow: coverShadow,
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                RawImage(
                  image: image,
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                  filterQuality: FilterQuality.medium,
                ),
                if (isBook)
                  PositionedDirectional(
                    start: 0,
                    top: 0,
                    bottom: 0,
                    width: isMiniature ? 5 : 10,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: AlignmentDirectional.centerStart,
                            end: AlignmentDirectional.centerEnd,
                            colors: [
                              Colors.black.withValues(alpha: 0.14),
                              Colors.white.withValues(alpha: 0.12),
                              Colors.black.withValues(alpha: 0.04),
                              Colors.transparent,
                            ],
                            stops: const [0.0, 0.35, 0.65, 1.0],
                          ),
                        ),
                      ),
                    ),
                  ),
                // Pure neutral 1px inset outline (zero palette fringe on artwork).
                MeowoSurface.imageInnerOutline(context, borderRadius: radius),
              ],
            ),
          );
        } else {
          coverWidget = Container(
            key: ValueKey('cover-placeholder-${document.id}'),
            decoration: BoxDecoration(
              color: MeowoSurface.cardColor(scheme),
              borderRadius: radius,
              border: MeowoSurface.hairlineBorder(context),
              boxShadow: coverShadow,
            ),
            child: Center(
              child: Icon(
                fallbackIcon,
                size: isMiniature ? 22 : 30,
                color: scheme.primary.withValues(alpha: 0.72),
              ),
            ),
          );
        }
        final reduced = MeowoMotion.reduce(context);
        final Widget switched = AnimatedSwitcher(
          duration: reduced ? Duration.zero : MeowoMotion.enterFast,
          reverseDuration: reduced ? Duration.zero : MeowoMotion.exitFast,
          switchInCurve: MeowoMotion.standard,
          switchOutCurve: MeowoMotion.exit,
          child: coverWidget,
        );
        if (isMiniature || document.pageCount <= 1) {
          return switched;
        }
        // Subtle physical stacked-page edge depth for multi-page books & notes.
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              left: 5,
              top: 3,
              right: -4,
              bottom: -1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: MeowoSurface.blockColor(scheme),
                  borderRadius: radius,
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: 0.7),
                    width: 0.6,
                  ),
                ),
              ),
            ),
            Positioned.fill(
              left: 2.5,
              top: 1.5,
              right: -2,
              bottom: -0.5,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: MeowoSurface.cardColor(scheme),
                  borderRadius: radius,
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: 0.72),
                    width: 0.6,
                  ),
                ),
              ),
            ),
            Positioned.fill(child: switched),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final activeSnippet = snippet;
    final deleted = document.isDeleted;
    final isBook = document.kind == DocumentKind.book;
    final author = isBook ? (document.author?.trim() ?? '') : '';
    final pageCount = document.pageCount;
    final position = isBook ? readingPosition : null;
    final hasProgress = position != null && pageCount > 0;
    final currentPage = position != null && pageCount > 0
        ? (position.pageIndex + 1).clamp(1, pageCount).toInt()
        : 0;
    final progressLabel = hasProgress
        ? l10n.readingProgressFormat(currentPage, pageCount)
        : '';
    final kindLabel = switch (document.kind) {
      DocumentKind.book => l10n.kindBook,
      DocumentKind.infinite => l10n.kindInfinite,
      DocumentKind.paged => l10n.kindPaged,
    };
    final badgeLabel = _distinctFormatBadge();
    final icon = switch (document.kind) {
      DocumentKind.book => Icons.menu_book_outlined,
      DocumentKind.infinite => Icons.open_with,
      DocumentKind.paged => Icons.description_outlined,
    };
    final updated = DateTime.fromMillisecondsSinceEpoch(document.updatedAt);
    final dateText =
        '${updated.year}-${updated.month.toString().padLeft(2, '0')}-${updated.day.toString().padLeft(2, '0')}';

    Widget buildMetaSection({
      Widget? trailingActions,
      double bodyEndInset = 0.0,
    }) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsetsDirectional.only(end: bodyEndInset),
            child: Text(
              document.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          if (author.isNotEmpty) ...[
            const SizedBox(height: 2),
            Padding(
              padding: EdgeInsetsDirectional.only(end: bodyEndInset),
              child: Text(
                author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeowoType.captionStyle(
                  scheme.onSurfaceVariant,
                  weight: FontWeight.w400,
                ),
              ),
            ),
          ],
          if (activeSnippet != null) ...[
            const SizedBox(height: 4),
            Padding(
              padding: EdgeInsetsDirectional.only(end: bodyEndInset),
              child: Semantics(
                container: true,
                label: l10n.searchMatchContext(activeSnippet.text),
                child: ExcludeSemantics(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: activeSnippet.before),
                        TextSpan(
                          text: activeSnippet.match,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            backgroundColor: scheme.tertiaryContainer,
                            color: scheme.onTertiaryContainer,
                          ),
                        ),
                        TextSpan(text: activeSnippet.after),
                      ],
                    ),
                    key: ValueKey('document-snippet-${document.id}'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.3,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 4),
          Padding(
            padding: EdgeInsetsDirectional.only(
              end: trailingActions == null ? bodyEndInset : 0.0,
            ),
            child: () {
              final largeText = MediaQuery.textScalerOf(context).scale(1.0) >= 1.35;
              final metaWrap = Wrap(
                spacing: 6,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '$kindLabel · ${pageCountText(l10n, document.pageCount)}',
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: MeowoType.captionStyle(
                      scheme.onSurfaceVariant,
                      weight: FontWeight.w400,
                    ),
                  ),
                  Text(
                    dateText,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: MeowoType.captionStyle(
                      scheme.onSurfaceVariant.withValues(alpha: 0.85),
                      weight: FontWeight.w400,
                      tabularFigures: true,
                    ),
                  ),
                  if (folderName != null && folderName!.isNotEmpty)
                    _buildFolderChip(context),
                ],
              );
              if (largeText && trailingActions != null) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: EdgeInsetsDirectional.only(end: bodyEndInset),
                      child: metaWrap,
                    ),
                    const SizedBox(height: 2),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: trailingActions,
                    ),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: metaWrap),
                  ?trailingActions,
                ],
              );
            }(),
          ),
          if (hasProgress) ...[
            const SizedBox(height: 6),
            Padding(
              padding: EdgeInsetsDirectional.only(end: bodyEndInset),
              child: Semantics(
                key: ValueKey('document-progress-${document.id}'),
                container: true,
                label: '${l10n.continueReading}: $progressLabel',
                child: ExcludeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        progressLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeowoType.captionStyle(
                          scheme.primary,
                          weight: FontWeight.w600,
                          tabularFigures: true,
                        ),
                      ),
                      const SizedBox(height: 3),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: currentPage / pageCount,
                          minHeight: 3.5,
                          backgroundColor: scheme.surfaceContainerHigh,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      );
    }

    if (heroSpotlight) {
      final percent = hasProgress
          ? ((currentPage / pageCount) * 100).round().clamp(1, 100)
          : null;
      final isLight = scheme.brightness == Brightness.light;
      return Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              scheme.primaryContainer.withValues(alpha: isLight ? 0.30 : 0.22),
              MeowoSurface.cardColor(scheme),
            ],
            stops: const [0.0, 0.52],
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: isLight
                ? Colors.black.withValues(alpha: 0.065)
                : Colors.white.withValues(alpha: 0.09),
            width: 0.85,
          ),
          boxShadow: MeowoSurface.elevatedShadows(context),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 18, 18),
              child: Row(
                children: [
                  SizedBox(
                    width: 112,
                    height: 150,
                    child: _buildCoverPreview(
                      context,
                      fallbackIcon: icon,
                      isMiniature: false,
                    ),
                  ),
                  const SizedBox(width: 24),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (badgeLabel != null)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.primary.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  badgeLabel,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.4,
                                    color: scheme.primary,
                                  ),
                                ),
                              ),
                            Text(
                              '$kindLabel · ${pageCountText(l10n, document.pageCount)} · $dateText',
                              style: TextStyle(
                                fontSize: 12,
                                color: scheme.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            if (folderName != null && folderName!.isNotEmpty)
                              _buildFolderChip(context),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          document.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                          ),
                        ),
                        if (author.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            author,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        if (hasProgress) ...[
                          Row(
                            children: [
                              Text(
                                progressLabel,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.primary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              const Spacer(),
                              if (percent != null)
                                Text(
                                  '$percent%',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: scheme.primary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          TweenAnimationBuilder<double>(
                            tween: Tween<double>(
                              end: currentPage / pageCount,
                            ),
                            duration: MeowoMotion.reduce(context)
                                ? Duration.zero
                                : MeowoMotion.enterFast,
                            curve: MeowoMotion.standard,
                            builder: (context, val, _) => ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: val,
                                minHeight: 5,
                                backgroundColor:
                                    scheme.surfaceContainerHighest,
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                        ],
                        Row(
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: onTap,
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsetsDirectional.fromSTEB(
                                  14,
                                  10,
                                  16,
                                  10,
                                ),
                              ),
                              icon: Icon(
                                isBook
                                    ? Icons.auto_stories_outlined
                                    : Icons.edit_outlined,
                                size: 17,
                              ),
                              label: Text(
                                hasProgress ? l10n.continueReading : l10n.open,
                              ),
                            ),
                            const Spacer(),
                            if (onToggleFavorite != null)
                              _buildFavoriteButton(context),
                            if (!(deleted && readOnly))
                              _buildMoreMenu(context, deleted),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (compactRow) {
      return Card(
        color: selected ? scheme.secondaryContainer : null,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
            child: Row(
              children: [
                MeowoReveal(
                  visible: selectionMode,
                  axis: Axis.horizontal,
                  slideOffset: const Offset(-0.15, 0),
                  alignment: AlignmentDirectional.centerStart,
                  child: Checkbox(
                    value: selected,
                    semanticLabel: document.title,
                    onChanged: (_) => onToggleSelection(),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                SizedBox(
                  width: 54,
                  height: 70,
                  child: _buildCoverPreview(
                    context,
                    fallbackIcon: icon,
                    isMiniature: true,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: buildMetaSection()),
                if (!selectionMode && onToggleFavorite != null)
                  _buildFavoriteButton(context, compact: true)
                else if (document.favorite && !selectionMode)
                  Padding(
                    padding: const EdgeInsets.only(right: 2),
                    child: Icon(Icons.star, size: 17, color: scheme.primary),
                  ),
                if (!selectionMode && !(deleted && readOnly))
                  _buildMoreMenu(context, deleted),
              ],
            ),
          ),
        ),
      );
    }

    final Widget? footerActions = selectionMode
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (onToggleFavorite != null)
                _buildFavoriteButton(context, compact: true)
              else if (document.favorite)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Icon(Icons.star, size: 15, color: scheme.primary),
                ),
              if (!(deleted && readOnly)) _buildMoreMenu(context, deleted),
            ],
          );

    final isLightCard = scheme.brightness == Brightness.light;
    return Card(
      color: selected
          ? scheme.primaryContainer.withValues(alpha: 0.35)
          : MeowoSurface.cardColor(scheme),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: selected
            ? BorderSide(color: scheme.primary, width: 1.8)
            : BorderSide(
                color: isLightCard
                    ? Colors.black.withValues(alpha: 0.07)
                    : Colors.white.withValues(alpha: 0.09),
                width: 0.85,
              ),
      ),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Concentric inset cover stage inside the white card shell so the
            // card boundary never dissolves into the page background and cover
            // thumbnails sit inside a crisp recessed gallery frame.
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: ColoredBox(
                          color: isLightCard
                              ? scheme.surfaceContainerHigh.withValues(
                                  alpha: 0.72,
                                )
                              : scheme.surfaceContainerHighest.withValues(
                                  alpha: 0.72,
                                ),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                            child: Center(
                              child: AspectRatio(
                                aspectRatio: 0.75,
                                child: _buildCoverPreview(
                                  context,
                                  fallbackIcon: icon,
                                  isMiniature: false,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (selectionMode)
                        Positioned(
                          left: 4,
                          top: 4,
                          child: Checkbox(
                            value: selected,
                            semanticLabel: document.title,
                            onChanged: (_) => onToggleSelection(),
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                      if (!selectionMode && badgeLabel != null)
                        PositionedDirectional(
                          start: 7,
                          top: 7,
                          child: ExcludeSemantics(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: MeowoSurface.cardColor(
                                  scheme,
                                ).withValues(alpha: 0.94),
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: Text(
                                badgeLabel,
                                style: MeowoType.badgeStyle(
                                  scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 10),
              child: buildMetaSection(
                trailingActions: footerActions,
                bodyEndInset: 8.0,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImportOverlay extends StatelessWidget {
  const _ImportOverlay({super.key, required this.workspace});
  final WorkspaceController workspace;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final label = switch (workspace.importKind) {
      ImportKind.pdf => 'PDF',
      ImportKind.epub => 'EPUB',
      ImportKind.markdown => 'Markdown',
      ImportKind.meowo => 'Meowo',
      null => '',
    };
    final phaseLabel = switch (workspace.importPhase) {
      'saving' => l10n.importPhaseSaving,
      'reading' => l10n.importPhaseReading,
      'done' => l10n.importPhaseDone,
      _ => l10n.importPhaseRendering,
    };
    return Stack(
      key: const ValueKey('import-progress'),
      children: [
        ModalBarrier(
          dismissible: false,
          color: Colors.black.withValues(alpha: 0.28),
        ),
        Center(
          child: Semantics(
            container: true,
            liveRegion: true,
            child: Card(
              elevation: 8,
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 22),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 30,
                        height: 30,
                        child: CircularProgressIndicator(strokeWidth: 3),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        l10n.importingTitle(label),
                        style: Theme.of(context).textTheme.titleMedium,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      LinearProgressIndicator(
                        value: workspace.importProgress,
                        minHeight: 5,
                        borderRadius: BorderRadius.circular(3),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        workspace.importTotal > 0
                            ? '$phaseLabel · ${l10n.importPagesProgress(workspace.importCompleted, workspace.importTotal)}'
                            : '$phaseLabel…',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        l10n.importKeepOpen,
                        style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}


class _NewDocumentSpec {
  const _NewDocumentSpec({
    required this.title,
    required this.preset,
    required this.landscape,
    required this.background,
  });

  final String title;
  final String preset;
  final bool landscape;
  final PageBackground background;
}

class _CreateDocumentDialog extends StatefulWidget {
  const _CreateDocumentDialog({required this.kind, this.scrollController});
  final DocumentKind kind;
  final ScrollController? scrollController;

  @override
  State<_CreateDocumentDialog> createState() => _CreateDocumentDialogState();
}

class _CreateDocumentDialogState extends State<_CreateDocumentDialog> {
  final TextEditingController _title = TextEditingController();
  bool _titleInitialized = false;
  String _preset = 'A4';
  bool _landscape = false;
  PageBackground _background = PageBackground.blank;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_titleInitialized) return;
    _titleInitialized = true;
    _title.text = widget.kind == DocumentKind.paged
        ? context.l10n.documentTitleDefaultPaged
        : context.l10n.documentTitleDefaultInfinite;
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Widget _buildFormContent(BuildContext context) {
    final l10n = context.l10n;
    final paged = widget.kind == DocumentKind.paged;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _title,
          autofocus: false,
          maxLength: 200,
          inputFormatters: const [Utf8ByteLimitTextInputFormatter(500)],
          decoration: InputDecoration(labelText: l10n.titleLabel),
        ),
        if (paged) ...[
          const SizedBox(height: 10),
          Text(
            l10n.paperPreset,
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 6),
          MeowoAnchoredMenuButton<String>(
            key: const ValueKey('new-doc-paper-preset'),
            tooltip: l10n.paperPreset,
            placement: MeowoMenuPlacement.belowStart,
            constraints: const BoxConstraints(minWidth: 220, maxWidth: 320),
            onSelected: (value) {
              if (value != _preset) setState(() => _preset = value);
            },
            itemBuilder: (context) => [
              for (final name in PaperSpec.presetNames)
                CheckedPopupMenuItem<String>(
                  value: name,
                  checked: name == _preset,
                  child: Text(name),
                ),
            ],
            child: Builder(
              builder: (context) {
                final scheme = Theme.of(context).colorScheme;
                return DecoratedBox(
                  decoration: ShapeDecoration(
                    color: MeowoSurface.floatingTileColor(scheme),
                    shape: MeowoSurface.superellipse(
                      12,
                      side: BorderSide(
                        color: MeowoSurface.dividerColor(scheme),
                        width: 0.9,
                      ),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.description_outlined,
                          size: MeowoIconSize.sm,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _preset,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(fontWeight: FontWeight.w500),
                          ),
                        ),
                        Icon(
                          Icons.unfold_more,
                          size: MeowoIconSize.sm,
                          color: scheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 6),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.paperLandscape),
            value: _landscape,
            onChanged: (value) => setState(() => _landscape = value),
          ),
        ],
        const SizedBox(height: 10),
        Text(
          l10n.paperBackground,
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option
                in paged ? PageBackground.values : kInfinitePageBackgrounds)
              _PaperTemplateCard(
                background: option,
                label: pageBackgroundLabel(l10n, option),
                selected: _background == option,
                onTap: () => setState(() => _background = option),
              ),
          ],
        ),
      ],
    );
  }

  void _submit(BuildContext context) {
    Navigator.pop(
      context,
      _NewDocumentSpec(
        title: _title.text.trim(),
        preset: _preset,
        landscape: _landscape,
        background: _background,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final paged = widget.kind == DocumentKind.paged;
    final title = paged ? l10n.newPagedTitle : l10n.newInfiniteTitle;
    final sc = widget.scrollController;
    if (sc != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 12, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: l10n.close,
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              controller: sc,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: _buildFormContent(context),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              8,
              20,
              14 + MediaQuery.paddingOf(context).bottom,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(l10n.cancel),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => _submit(context),
                  child: Text(l10n.create),
                ),
              ],
            ),
          ),
        ],
      );
    }
    return AlertDialog(
      scrollable: true,
      title: Text(title),
      content: SizedBox(width: 400, child: _buildFormContent(context)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => _submit(context),
          child: Text(l10n.create),
        ),
      ],
    );
  }
}

/// GPU-composited directional Shared-Axis Y transition for switching between
/// Library sidebar destinations (All, Favorites, Trash, Folders).
///
/// Moving down the sidebar glides outgoing content slightly up and lifts the
/// incoming destination gently from below; moving up reverses the axis; layout
/// toggles (`direction == 0`) use a neutral fade-through with subtle scale lift.
class _LibraryDestinationSwitcher extends StatelessWidget {
  const _LibraryDestinationSwitcher({
    required this.direction,
    required this.child,
  });

  final int direction;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MeowoMotion.reduce(context)) {
      return child;
    }
    return ClipRect(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 210),
        reverseDuration: const Duration(milliseconds: 145),
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: Alignment.topCenter,
          fit: StackFit.expand,
          children: [
            ...previousChildren,
            ?currentChild,
          ],
        ),
        transitionBuilder: (widget, animation) {
          final isIncoming = widget.key == child.key;
          final dir = direction.toDouble();
          if (isIncoming) {
            final opacity = animation.drive(
              CurveTween(
                curve: const Interval(0.14, 1.0, curve: Curves.easeOutCubic),
              ),
            );
            final move = animation.drive(
              CurveTween(curve: Curves.easeOutCubic),
            );
            Widget inner = ScaleTransition(
              scale: Tween<double>(begin: 0.988, end: 1.0).animate(move),
              child: RepaintBoundary(child: widget),
            );
            if (dir != 0.0) {
              inner = SlideTransition(
                position: Tween<Offset>(
                  begin: Offset(0, 0.022 * dir),
                  end: Offset.zero,
                ).animate(move),
                child: inner,
              );
            }
            return FadeTransition(opacity: opacity, child: inner);
          }
          final outOpacity = animation.drive(
            CurveTween(
              curve: const Interval(0.45, 1.0, curve: Curves.easeInCubic),
            ),
          );
          Widget outInner = RepaintBoundary(child: widget);
          if (dir != 0.0) {
            outInner = SlideTransition(
              position: Tween<Offset>(
                begin: Offset(0, -0.014 * dir),
                end: Offset.zero,
              ).animate(
                animation.drive(CurveTween(curve: Curves.easeInCubic)),
              ),
              child: outInner,
            );
          }
          return IgnorePointer(
            child: FadeTransition(opacity: outOpacity, child: outInner),
          );
        },
        child: child,
      ),
    );
  }
}

/// Synchronized vertical axis transition for the Library header title + count
/// so the heading tracks the exact sidebar travel direction alongside the grid.
class _LibraryHeaderAxisSwitcher extends StatelessWidget {
  const _LibraryHeaderAxisSwitcher({
    required this.valueKey,
    required this.direction,
    required this.child,
  });

  final String valueKey;
  final int direction;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MeowoMotion.reduce(context)) {
      return child;
    }
    final key = ValueKey(valueKey);
    return ClipRect(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 190),
        reverseDuration: const Duration(milliseconds: 130),
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: AlignmentDirectional.centerStart,
          children: [
            ...previousChildren,
            ?currentChild,
          ],
        ),
        transitionBuilder: (widget, animation) {
          final isIncoming = widget.key == key;
          final dir = direction == 0 ? 1.0 : direction.toDouble();
          if (isIncoming) {
            final curve = animation.drive(
              CurveTween(curve: Curves.easeOutCubic),
            );
            return FadeTransition(
              opacity: animation.drive(
                CurveTween(
                  curve: const Interval(0.15, 1.0, curve: Curves.easeOut),
                ),
              ),
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: Offset(0, 0.24 * dir),
                  end: Offset.zero,
                ).animate(curve),
                child: widget,
              ),
            );
          }
          return FadeTransition(
            opacity: animation.drive(
              CurveTween(
                curve: const Interval(0.45, 1.0, curve: Curves.easeIn),
              ),
            ),
            child: SlideTransition(
              position: Tween<Offset>(
                begin: Offset(0, -0.18 * dir),
                end: Offset.zero,
              ).animate(
                animation.drive(CurveTween(curve: Curves.easeInCubic)),
              ),
              child: widget,
            ),
          );
        },
        child: KeyedSubtree(key: key, child: child),
      ),
    );
  }
}

/// Tight GPU-composited micro-stagger wave for the top visible cards when a
/// Library destination mounts (initial launch or sidebar switch). Cards past
/// index 7 bypass this widget so scrolling stays 100% immediate.
class _LibraryCardEntrance extends StatefulWidget {
  const _LibraryCardEntrance({
    required this.index,
    required this.direction,
    required this.child,
  });

  final int index;
  final int direction;
  final Widget child;

  @override
  State<_LibraryCardEntrance> createState() => _LibraryCardEntranceState();
}

class _LibraryCardEntranceState extends State<_LibraryCardEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 175),
  );
  late final CurvedAnimation _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );
  Timer? _delayTimer;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MeowoMotion.reduce(context)) {
      _controller.value = 1.0;
      return;
    }
    final delayMs = (widget.index * 16).clamp(0, 96);
    if (delayMs == 0) {
      _controller.forward();
    } else {
      _delayTimer = Timer(Duration(milliseconds: delayMs), () {
        if (mounted) _controller.forward();
      });
    }
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dir = widget.direction == 0 ? 1.0 : widget.direction.toDouble();
    return FadeTransition(
      opacity: _curve,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: Offset(0, 0.045 * dir),
          end: Offset.zero,
        ).animate(_curve),
        child: widget.child,
      ),
    );
  }
}

/// Gentle GPU-composited entrance for Library empty-state views so switching
/// into Favorites, Trash, or an empty Folder feels alive and deliberate.
class _LibraryEmptyEntrance extends StatefulWidget {
  const _LibraryEmptyEntrance({
    required this.direction,
    required this.child,
  });

  final int direction;
  final Widget child;

  @override
  State<_LibraryEmptyEntrance> createState() => _LibraryEmptyEntranceState();
}

class _LibraryEmptyEntranceState extends State<_LibraryEmptyEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  late final CurvedAnimation _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MeowoMotion.reduce(context)) {
      _controller.value = 1.0;
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _curve,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.96, end: 1.0).animate(_curve),
        child: widget.child,
      ),
    );
  }
}

/// Visual miniature paper template tile rendered live via [paintPaperBackground].
class _PaperTemplateCard extends StatelessWidget {
  const _PaperTemplateCard({
    required this.background,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final PageBackground background;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: ChoiceChip(
        key: ValueKey('paper-template-${background.name}'),
        selected: selected,
        showCheckmark: false,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.all(6),
        labelPadding: EdgeInsets.zero,
        backgroundColor: MeowoSurface.blockColor(scheme),
        selectedColor: scheme.primaryContainer,
        side: BorderSide(
          color: selected ? scheme.primary : MeowoSurface.dividerColor(scheme),
          width: selected ? 1.8 : 0.9,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MeowoRadius.sm),
        ),
        onSelected: (_) => onTap(),
        label: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 70, maxWidth: 108),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  ExcludeSemantics(
                    child: RepaintBoundary(
                      child: SizedBox(
                        width: 54,
                        height: 66,
                        child: CustomPaint(
                          painter: _PaperTemplatePreviewPainter(
                            background,
                            borderColor: MeowoSurface.dividerColor(scheme),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (selected)
                    Positioned(
                      right: -4,
                      top: -4,
                      child: Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.check_rounded,
                          size: 12,
                          color: scheme.onPrimary,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? scheme.onPrimaryContainer : scheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PaperTemplatePreviewPainter extends CustomPainter {
  const _PaperTemplatePreviewPainter(
    this.background, {
    required this.borderColor,
  });

  final PageBackground background;
  final Color borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    // Scale down a miniature 280x350 page so rulings/grid/Cornell lines read crisply.
    const scale = 0.2;
    canvas.save();
    canvas.scale(scale);
    paintPaperBackground(
      canvas,
      Rect.fromLTWH(0, 0, size.width / scale, size.height / scale),
      background,
      paperTone: PaperTone.paper,
    );
    canvas.restore();
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.75,
    );
  }

  @override
  bool shouldRepaint(covariant _PaperTemplatePreviewPainter oldDelegate) =>
      oldDelegate.background != background ||
      oldDelegate.borderColor != borderColor;
}
