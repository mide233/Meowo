import 'dart:async';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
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
part 'library_actions.dart';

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
    this.ownPopScope = true,
    this.onSelectingChanged,
  });

  final WorkspaceController workspace;
  final Widget? topTabsBar;
  final bool showPortraitChrome;
  final bool showWideSidebar;
  final Listenable? openLocationsSignal;
  final double topContentInset;
  final ValueListenable<double>? topHeaderCollapseOffset;
  final double bottomContentInset;
  final bool ownPopScope;
  final ValueChanged<bool>? onSelectingChanged;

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

  bool _lastNotifiedSelecting = false;

  void _emitSelectingChanged() {
    if (_selecting == _lastNotifiedSelecting) return;
    _lastNotifiedSelecting = _selecting;
    widget.onSelectingChanged?.call(_selecting);
  }

  void _onCatalogChanged() {
    if (!mounted) return;
    var needsSetState = false;
    if (_lastWorkspaceEpoch != workspace.workspaceEpoch) {
      _lastWorkspaceEpoch = workspace.workspaceEpoch;
      _coverCache.reset();
      _customCovers.clear();
      if (_selecting || _selected.isNotEmpty) {
        _selecting = false;
        _selected.clear();
        _emitSelectingChanged();
        needsSetState = true;
      }
    }
    final nextDestKey = _loadedDestKey;
    if (_lastLoadedDestKey != null && nextDestKey != _lastLoadedDestKey) {
      if (_selecting || _selected.isNotEmpty) {
        _selecting = false;
        _selected.clear();
        _emitSelectingChanged();
        needsSetState = true;
      }
    }
    if (!(_debounce?.isActive ?? false) && _search.text != workspace.query) {
      final q = workspace.query;
      _search.value = TextEditingValue(
        text: q,
        selection: TextSelection.collapsed(offset: q.length),
      );
    }
    if (needsSetState) setState(() {});
  }

  bool handleBack() {
    if (_selecting) {
      setState(() {
        _selecting = false;
        _selected.clear();
      });
      _emitSelectingChanged();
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
        if (flat[i].folder.id == folderId) return 4 + i;
      }
      return 4;
    }
    return switch (filter) {
      LibraryFilter.all => 0,
      LibraryFilter.favorites => 1,
      LibraryFilter.trash => 2,
      LibraryFilter.uncategorized => 3,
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
      _destEntranceCutoff = DateTime.now().add(const Duration(milliseconds: 320));
      return;
    }
    if (key != _lastLoadedDestKey) {
      _destDirection = ordinal >= _lastLoadedDestOrdinal ? 1 : -1;
      _lastLoadedDestKey = key;
      _lastLoadedDestOrdinal = ordinal;
      _lastListView = _listView;
      _destEntranceCutoff = DateTime.now().add(const Duration(milliseconds: 320));
    } else if (_listView != _lastListView) {
      // Neutral fade-through for Grid <-> List layout swaps on the same page.
      _destDirection = 0;
      _lastListView = _listView;
      _destEntranceCutoff = DateTime.now().add(const Duration(milliseconds: 320));
    }
  }

  @override
  void initState() {
    super.initState();
    _search.text = workspace.query;
    _lastWorkspaceEpoch = workspace.workspaceEpoch;
    _coverCache = DocumentCoverCache(repository: workspace.repository);
    widget.openLocationsSignal?.addListener(_onExternalOpenLocations);
    workspace.catalogListenable.addListener(_onCatalogChanged);
  }

  void _onExternalOpenLocations() {
    if (mounted) unawaited(_openLocationsSheet());
  }

  @override
  void didUpdateWidget(covariant LibraryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspace != workspace) {
      oldWidget.workspace.catalogListenable.removeListener(_onCatalogChanged);
      workspace.catalogListenable.addListener(_onCatalogChanged);
    }
    if (oldWidget.openLocationsSignal != widget.openLocationsSignal) {
      oldWidget.openLocationsSignal?.removeListener(_onExternalOpenLocations);
      widget.openLocationsSignal?.addListener(_onExternalOpenLocations);
    }
    if (!oldWidget.showPortraitChrome && widget.showPortraitChrome) {
      final query = workspace.query;
      if (_search.text != query) {
        _search.value = TextEditingValue(
          text: query,
          selection: TextSelection.collapsed(offset: query.length),
        );
      }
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
    workspace.catalogListenable.removeListener(_onCatalogChanged);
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
    _emitSelectingChanged();
  }

  void _startSelection([String? id]) {
    setState(() {
      _selecting = true;
      _selected.clear();
      if (id != null) _selected.add(id);
    });
    _emitSelectingChanged();
  }

  void _toggleSelection(String id) {
    setState(() {
      if (!_selected.add(id)) _selected.remove(id);
      if (_selected.isEmpty) _selecting = false;
    });
    _emitSelectingChanged();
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
        _syncDestinationMotion();
        final width = MediaQuery.sizeOf(context).width;
        final wide = !widget.showWideSidebar || width >= 900;
        final reduced = MeowoMotion.reduce(context);
        final stack = Stack(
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
        );
        if (!widget.ownPopScope) return stack;
        return PopScope(
          canPop: !_selecting,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _selecting) handleBack();
          },
          child: stack,
        );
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
          final showHero = _shouldShowHeroSpotlight(
            availableWidth: constraints.maxWidth,
            docCount: docs.length,
          );
          final gridDocs = showHero ? docs.sublist(1) : docs;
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
              else ...[
                if (showHero)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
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
                    14,
                    showHero ? 0 : 4,
                    14,
                    28 + widget.bottomContentInset,
                  ),
                  sliver: SliverGrid(
                    gridDelegate: delegate,
                    delegate: SliverChildBuilderDelegate(
                      (context, index) => _wrapCardEntrance(
                        index: showHero ? index + 1 : index,
                        child: _buildDocumentCard(context, gridDocs[index]),
                      ),
                      childCount: gridDocs.length,
                    ),
                  ),
                ),
              ],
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
          MeowoHomeTopBar(workspace: workspace),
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

  void _setState(VoidCallback fn) => setState(fn);

}
