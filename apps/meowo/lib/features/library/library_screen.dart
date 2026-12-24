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
import '../../ui/confirm_dialog.dart';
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

part 'library_location_list.dart';
part 'library_document_card.dart';
part 'library_create_dialog.dart';
part 'library_transitions.dart';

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
    final mainColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MeowoTopTabsReveal(topTabsBar: widget.topTabsBar),
        Expanded(child: _buildMain(context, wide: true)),
      ],
    );
    if (!widget.showWideSidebar) {
      return mainColumn;
    }
    return Row(
      children: [
        MeowoWideSidebar(
          navigation: LibraryLocationList(
            workspace: workspace,
            onChanged: _clearSelection,
          ),
          onSettingsTap: _showSettings,
          settingsPadding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
          settingsRadius: 12,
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
          MeowoTopTabsReveal(topTabsBar: widget.topTabsBar),
          Expanded(child: _buildMain(context, wide: false)),
        ],
      ),
    );
  }

  /// FlClash-style adaptive sheet replacing the portrait sidebar/drawer so
  /// users can switch between All / Favorites / Trash and manage folders cleanly.
  Future<void> _openLocationsSheet() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await showMeowoListSheet<void>(
      context: context,
      builder: (sheetContext, scrollController) => ListenableBuilder(
        listenable: workspace.catalogListenable,
        builder: (context, _) {
          final l10n = context.l10n;
          final scheme = Theme.of(context).colorScheme;
          return Column(
            children: [
              MeowoSheetHeader(
                title: l10n.folders,
                onClose: () => Navigator.of(sheetContext).pop(),
                action: workspace.readOnly
                    ? null
                    : TextButton.icon(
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

  Widget _buildTrashAction(BuildContext context, {required bool wide}) {
    final l10n = context.l10n;
    if (workspace.loadedFilter != LibraryFilter.trash ||
        _selecting ||
        workspace.readOnly ||
        workspace.documents.isEmpty) {
      return const SizedBox.shrink();
    }
    final hPad = paneHorizontalPadding(context, wide: wide);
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
    final hPad = paneHorizontalPadding(context, wide: wide);
    return Padding(
      padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 0),
      child: _selectionBar(context),
    );
  }

  Widget _buildErrorBanner(BuildContext context, {required bool wide}) {
    if (workspace.error == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final hPad = paneHorizontalPadding(context, wide: wide);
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
    final hPad = paneHorizontalPadding(context, wide: wide);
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
    final hPad = paneHorizontalPadding(context, wide: wide);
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
