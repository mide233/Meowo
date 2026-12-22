import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/anchored_menu.dart';
import '../../ui/controls.dart';
import '../../ui/error_feedback.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/theme.dart';
import '../../ui/tokens.dart';
import 'editor_controller.dart';
import 'ink_geometry.dart';
import 'stamp_library.dart';
import 'text_style_dialog.dart';
import 'tool_nibs.dart';

/// Shared top bar height used by both Note/Annotate [EditorTopBar] and Book
/// [ReaderTopChrome] so switching tabs or modes never shifts the top chrome.
const double kMeowoWorkspaceTopBarHeight = MeowoControl.topBarHeight;

class EditorScreenActions {
  const EditorScreenActions({
    required this.onBack,
    required this.onRename,
    required this.onExportMeowo,
    required this.onExportPng,
    required this.onExportPdf,
    required this.onExportMarkdown,
    this.onCopyPageLink,
    this.onClipRegionToStudyBoard,
    this.onPeekCompanionNote,
    this.onToggleAudioNotes,
    required this.onOpenAttachments,
    required this.onPickColor,
    required this.onPickWidth,
    required this.onPickPressureCurve,
    required this.onInsertText,
    required this.onInsertImage,
    required this.onInsertAttachment,
    required this.onInsertBody,
    this.onOpenStamps,
    this.onToggleRuler,
    required this.onPickPageBackground,
    this.onPickPageMargins,
    required this.onOpenPagePicker,
    required this.onAddPage,
    required this.onDuplicatePage,
    required this.onDeletePage,
    this.onRenameCurrentSheet,
    required this.onResetInfiniteOrigin,
    required this.onFitInfiniteContent,
    this.onRelayoutMindmap,
    this.onStartMindmapPresentation,
    this.onToggleMinimap,
    this.minimapVisible = false,
    required this.onFitPage,
    required this.onToggleLayers,
    required this.onEditSelection,
    required this.onFitTextSelection,
    required this.onOpenSelectionAttachment,
    required this.onToggleLassoRectangle,
    required this.onOpenSearch,
    required this.onOpenOutline,
    required this.onOpenPageText,
    required this.onToggleBookmark,
    required this.onOpenBookmarks,
    required this.onEnterReadingMode,
  });

  final VoidCallback onBack;
  final VoidCallback onRename;
  final VoidCallback onExportMeowo;
  final VoidCallback onExportPng;
  final VoidCallback onExportPdf;
  final VoidCallback onExportMarkdown;
  final VoidCallback? onCopyPageLink;
  final VoidCallback? onClipRegionToStudyBoard;
  final VoidCallback? onPeekCompanionNote;
  final VoidCallback? onToggleAudioNotes;
  final VoidCallback onOpenAttachments;
  final VoidCallback onPickColor;
  final VoidCallback onPickWidth;
  final VoidCallback onPickPressureCurve;
  final VoidCallback onInsertText;
  final VoidCallback onInsertImage;
  final VoidCallback onInsertAttachment;
  final VoidCallback onInsertBody;
  final VoidCallback? onOpenStamps;
  final VoidCallback? onToggleRuler;
  final VoidCallback onPickPageBackground;
  final VoidCallback? onPickPageMargins;
  final VoidCallback onOpenPagePicker;
  final VoidCallback onAddPage;
  final VoidCallback onDuplicatePage;
  final VoidCallback onDeletePage;
  final VoidCallback? onRenameCurrentSheet;
  final VoidCallback onResetInfiniteOrigin;
  final VoidCallback onFitInfiniteContent;
  final VoidCallback? onRelayoutMindmap;
  final VoidCallback? onStartMindmapPresentation;
  final VoidCallback? onToggleMinimap;
  final bool minimapVisible;
  final VoidCallback onFitPage;
  final VoidCallback onToggleLayers;
  final VoidCallback onEditSelection;
  final VoidCallback onFitTextSelection;
  final VoidCallback onOpenSelectionAttachment;
  final VoidCallback onToggleLassoRectangle;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenOutline;
  final VoidCallback onOpenPageText;
  final VoidCallback onToggleBookmark;
  final VoidCallback onOpenBookmarks;
  final VoidCallback onEnterReadingMode;
}

class EditorTopBar extends StatelessWidget {
  const EditorTopBar({
    super.key,
    required this.controller,
    required this.actions,
    this.leadingTabsSlot,
    this.focusMode = false,
    this.onToggleFocus,
    this.navPanelOpen = false,
    this.layersPanelOpen = false,
    this.onToggleNavPanel,
    this.animateTrailing = false,
  });

  final EditorController controller;
  final EditorScreenActions actions;
  final Widget? leadingTabsSlot;
  final bool focusMode;
  final VoidCallback? onToggleFocus;
  final bool navPanelOpen;
  final bool layersPanelOpen;
  final VoidCallback? onToggleNavPanel;
  final bool animateTrailing;

  Future<void> _exportSelected(BuildContext context, String value) async {
    switch (value) {
      case 'meowo':
        actions.onExportMeowo();
      case 'markdown':
        actions.onExportMarkdown();
      case 'copyPageLink':
        actions.onCopyPageLink?.call();
      case 'clipRegion':
        actions.onClipRegionToStudyBoard?.call();
      case 'companionPeek':
        actions.onPeekCompanionNote?.call();
      case 'audioNotes':
        actions.onToggleAudioNotes?.call();
      case 'png':
        actions.onExportPng();
      case 'pdf':
        actions.onExportPdf();
      case 'attachments':
        actions.onOpenAttachments();
      case 'pressure':
        actions.onPickPressureCurve();
      case 'search':
        actions.onOpenSearch();
      case 'outline':
        actions.onOpenOutline();
      case 'pageText':
        actions.onOpenPageText();
      case 'bookmark':
        actions.onToggleBookmark();
      case 'bookmarks':
        actions.onOpenBookmarks();
      case 'overview':
        actions.onOpenPagePicker();
      case 'readingMode':
        actions.onEnterReadingMode();
      case 'margins':
        actions.onPickPageMargins?.call();
      case 'focus':
        onToggleFocus?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final compact = MediaQuery.sizeOf(context).width < 620;
    return Material(
      color: scheme.surface,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kMeowoWorkspaceTopBarHeight),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              IconButton(
                tooltip: l10n.backToLibrary,
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: MeowoControl.toolbarIconConstraints,
                onPressed: actions.onBack,
                icon: const Icon(Icons.arrow_back, size: MeowoIconSize.md),
              ),
              if (onToggleNavPanel != null)
                IconButton(
                  key: const ValueKey('editor-nav-toggle'),
                  tooltip: controller.meta.isBook
                      ? l10n.readerOutline
                      : l10n.pageOverview,
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: MeowoControl.toolbarIconConstraints,
                  isSelected: navPanelOpen,
                  onPressed: onToggleNavPanel,
                  icon: Icon(
                    navPanelOpen
                        ? Icons.view_sidebar
                        : Icons.view_sidebar_outlined,
                    size: MeowoIconSize.md,
                    color: navPanelOpen ? scheme.primary : null,
                  ),
                ),
              if (leadingTabsSlot != null)
                Expanded(child: leadingTabsSlot!)
              else
                Expanded(
                  child: Semantics(
                    button: !controller.readOnly,
                    enabled: !controller.readOnly,
                    label: controller.meta.title,
                    hint: controller.readOnly ? null : l10n.renameDocument,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: controller.readOnly ? null : actions.onRename,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: ExcludeSemantics(
                                child: Text(
                                  controller.meta.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleMedium,
                                ),
                              ),
                            ),
                            if (controller.readOnly)
                              Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: Icon(
                                  Icons.lock_outline,
                                  size: 15,
                                  color: scheme.outline,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              MeowoEntranceFadeSlide(
                enabled: animateTrailing,
                offset: const Offset(0.08, 0),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (leadingTabsSlot == null)
                      EditorSaveIndicator(
                        controller: controller,
                        compact: compact,
                      ),
                    IconButton(
                      tooltip: l10n.undo,
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: MeowoControl.toolbarIconConstraints,
                      onPressed: controller.canUndo ? controller.undo : null,
                      icon: const Icon(Icons.undo, size: MeowoIconSize.md),
                    ),
                    IconButton(
                      tooltip: l10n.redo,
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: MeowoControl.toolbarIconConstraints,
                      onPressed: controller.canRedo ? controller.redo : null,
                      icon: const Icon(Icons.redo, size: MeowoIconSize.md),
                    ),
                    IconButton(
                      tooltip: l10n.layers,
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: MeowoControl.toolbarIconConstraints,
                      isSelected: layersPanelOpen,
                      onPressed: actions.onToggleLayers,
                      icon: Icon(
                        layersPanelOpen
                            ? Icons.layers
                            : Icons.layers_outlined,
                        size: MeowoIconSize.md,
                        color: layersPanelOpen ? scheme.primary : null,
                      ),
                    ),
                    if (controller.meta.isBook && !compact)
                      IconButton(
                        key: const ValueKey('editor-reading-mode'),
                        tooltip: l10n.readingMode,
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: MeowoControl.toolbarIconConstraints,
                  onPressed: actions.onEnterReadingMode,
                  icon: const Icon(
                    Icons.chrome_reader_mode_outlined,
                    size: MeowoIconSize.md,
                  ),
                ),
              MeowoAnchoredMenuButton<String>(
                tooltip: controller.meta.isBook ? l10n.readerMenu : l10n.export,
                icon: const Icon(Icons.more_vert, size: MeowoIconSize.md),
                iconSize: MeowoIconSize.md,
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 288, maxWidth: 348),
                onSelected: (value) => _exportSelected(context, value),
                itemBuilder: (context) {
                  final quickActions = <_QuickMenuAction>[
                    if (controller.meta.isBook && compact)
                      _QuickMenuAction(
                        value: 'readingMode',
                        icon: Icons.chrome_reader_mode_outlined,
                        label: l10n.readingMode,
                        highlight: true,
                      ),
                    _QuickMenuAction(
                      tileKey: controller.meta.isBook
                          ? null
                          : const ValueKey('editor-menu-note-search'),
                      value: 'search',
                      icon: Icons.search,
                      label: l10n.readerSearch,
                    ),
                    if (actions.onToggleAudioNotes != null)
                      _QuickMenuAction(
                        tileKey: const ValueKey('menu-audio-notes'),
                        value: 'audioNotes',
                        icon: Icons.mic_none_rounded,
                        label: l10n.audioNotesTitle,
                      ),
                    if (onToggleFocus != null && !compact)
                      _QuickMenuAction(
                        tileKey: const ValueKey('editor-focus-toggle'),
                        value: 'focus',
                        icon: focusMode
                            ? Icons.fullscreen_exit
                            : Icons.fullscreen,
                        label: focusMode ? l10n.exitFocusMode : l10n.focusMode,
                        highlight: focusMode,
                      ),
                  ];

                  final setupActions = <_QuickMenuAction>[
                    _QuickMenuAction(
                      value: 'attachments',
                      icon: Icons.attach_file,
                      label: l10n.attachments,
                    ),
                    if (!controller.readOnly && !controller.meta.isInfinite)
                      _QuickMenuAction(
                        tileKey: const ValueKey('menu-page-margins'),
                        value: 'margins',
                        icon: Icons.padding_outlined,
                        label: l10n.pageMargins,
                      ),
                    if (!controller.readOnly)
                      _QuickMenuAction(
                        value: 'pressure',
                        icon: Icons.show_chart,
                        label: l10n.pressureCurve,
                      ),
                  ];

                  final extraItems = <PopupMenuEntry<String>>[
                    if (controller.meta.isBook) ...[
                      PopupMenuItem(
                        height: 40,
                        value: 'bookmark',
                        enabled: !controller.readOnly,
                        child: _EditorMenuRow(
                          icon: controller.isCurrentPageBookmarked
                              ? Icons.bookmark
                              : Icons.bookmark_border,
                          label: controller.isCurrentPageBookmarked
                              ? l10n.readerBookmarkRemove
                              : l10n.readerBookmarkAdd,
                          selected: controller.isCurrentPageBookmarked,
                          enabled: !controller.readOnly,
                        ),
                      ),
                      PopupMenuItem(
                        height: 40,
                        value: 'pageText',
                        child: _EditorMenuRow(
                          icon: Icons.article_outlined,
                          label: l10n.readerPageText,
                        ),
                      ),
                      if (actions.onClipRegionToStudyBoard != null &&
                          !(controller.meta.book?.encrypted ?? false) &&
                          controller.repository.supportsNativeRgbaRender &&
                          !(controller.page?.isNotePage ?? true))
                        PopupMenuItem(
                          height: 40,
                          key: const ValueKey('editor-clip-region'),
                          value: 'clipRegion',
                          child: _EditorMenuRow(
                            icon: Icons.screenshot_outlined,
                            label: l10n.clipRegionToClipboard,
                          ),
                        ),
                      if (actions.onPeekCompanionNote != null)
                        PopupMenuItem(
                          height: 40,
                          key: const ValueKey('menu-companion-peek'),
                          value: 'companionPeek',
                          child: _EditorMenuRow(
                            icon: Icons.sticky_note_2_outlined,
                            label: l10n.companionPeekTitle,
                          ),
                        ),
                    ],
                    if (actions.onCopyPageLink != null)
                      PopupMenuItem(
                        height: 40,
                        key: const ValueKey('editor-copy-page-link'),
                        value: 'copyPageLink',
                        child: _EditorMenuRow(
                          icon: Icons.link_rounded,
                          label: l10n.copyPageLink,
                        ),
                      ),
                  ];

                  return [
                    if (quickActions.isNotEmpty) ...[
                      _QuickActionsMenuEntry(actions: quickActions),
                      const PopupMenuDivider(height: 10),
                    ],
                    if (extraItems.isNotEmpty) ...[
                      ...extraItems,
                      const PopupMenuDivider(height: 10),
                    ],
                    _QuickActionsMenuEntry(actions: setupActions),
                    const PopupMenuDivider(height: 10),
                    _ExportGridMenuEntry(
                      title: l10n.export,
                      actions: [
                        _QuickMenuAction(
                          value: 'pdf',
                          icon: Icons.picture_as_pdf_outlined,
                          label: l10n.exportPdf,
                        ),
                        _QuickMenuAction(
                          value: 'png',
                          icon: Icons.image_outlined,
                          label: l10n.exportPng,
                        ),
                        _QuickMenuAction(
                          value: 'markdown',
                          icon: Icons.description_outlined,
                          label: l10n.exportMarkdown,
                        ),
                        _QuickMenuAction(
                          value: 'meowo',
                          icon: Icons.inventory_2_outlined,
                          label: l10n.exportMeowo,
                        ),
                      ],
                    ),
                  ];
                },
              ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickMenuAction {
  const _QuickMenuAction({
    this.tileKey,
    required this.value,
    required this.icon,
    required this.label,
    this.highlight = false,
  });

  final Key? tileKey;
  final String value;
  final IconData icon;
  final String label;
  final bool highlight;
}

class _QuickActionsMenuEntry extends PopupMenuEntry<String> {
  const _QuickActionsMenuEntry({required this.actions});

  final List<_QuickMenuAction> actions;

  @override
  double get height => 74;

  @override
  bool represents(String? value) =>
      actions.any((action) => action.value == value);

  @override
  State<_QuickActionsMenuEntry> createState() => _QuickActionsMenuEntryState();
}

class _QuickActionsMenuEntryState extends State<_QuickActionsMenuEntry> {
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
      child: Row(
        children: [
          for (var i = 0; i < widget.actions.length; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            Expanded(
              child: _QuickTileButton(
                action: widget.actions[i],
                scheme: scheme,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _QuickTileButton extends StatelessWidget {
  const _QuickTileButton({required this.action, required this.scheme});

  final _QuickMenuAction action;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final bg = action.highlight
        ? scheme.primaryContainer
        : MeowoSurface.floatingTileColor(scheme);
    final fg = action.highlight ? scheme.onPrimaryContainer : scheme.onSurface;
    final iconColor = action.highlight
        ? scheme.primary
        : scheme.onSurfaceVariant;
    return Material(
      key: action.tileKey,
      color: bg,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          if (ModalRoute.of(context)?.isCurrent ?? false) {
            Navigator.of(context).pop(action.value);
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 9),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(action.icon, size: 19, color: iconColor),
              const SizedBox(height: 4),
              Text(
                action.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: action.highlight
                      ? FontWeight.w600
                      : FontWeight.w500,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExportGridMenuEntry extends PopupMenuEntry<String> {
  const _ExportGridMenuEntry({required this.title, required this.actions});

  final String title;
  final List<_QuickMenuAction> actions;

  @override
  double get height => 112;

  @override
  bool represents(String? value) =>
      actions.any((action) => action.value == value);

  @override
  State<_ExportGridMenuEntry> createState() => _ExportGridMenuEntryState();
}

class _ExportGridMenuEntryState extends State<_ExportGridMenuEntry> {
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final firstRow = widget.actions.take(2).toList();
    final secondRow = widget.actions.skip(2).take(2).toList();
    Widget buildPill(_QuickMenuAction action) {
      return Expanded(
        child: Material(
          color: MeowoSurface.floatingTileColor(scheme),
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              if (ModalRoute.of(context)?.isCurrent ?? false) {
                Navigator.of(context).pop(action.value);
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Row(
                children: [
                  Icon(action.icon, size: 16, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      action.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 2, 10, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
            child: Text(
              widget.title,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          Row(
            children: [
              buildPill(firstRow[0]),
              const SizedBox(width: 6),
              buildPill(firstRow[1]),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              buildPill(secondRow[0]),
              const SizedBox(width: 6),
              buildPill(secondRow[1]),
            ],
          ),
        ],
      ),
    );
  }
}

class _EditorMenuRow extends StatelessWidget {
  const _EditorMenuRow({
    required this.icon,
    required this.label,
    this.selected = false,
    this.enabled = true,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = selected;
    final fg = !enabled
        ? scheme.onSurface.withValues(alpha: 0.38)
        : (accent ? scheme.primary : scheme.onSurface);
    final iconColor = !enabled
        ? scheme.onSurface.withValues(alpha: 0.38)
        : (accent ? scheme.primary : scheme.onSurfaceVariant);
    return Row(
      children: [
        Icon(icon, size: MeowoIconSize.sm, color: iconColor),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MeowoType.bodyStyle(
              fg,
              weight: accent ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
        if (selected) ...[
          const SizedBox(width: 8),
          Icon(Icons.check, size: MeowoIconSize.xs, color: scheme.primary),
        ],
      ],
    );
  }
}

class EditorSaveIndicator extends StatefulWidget {
  const EditorSaveIndicator({
    super.key,
    required this.controller,
    required this.compact,
  });

  final EditorController controller;
  final bool compact;

  @override
  State<EditorSaveIndicator> createState() => _EditorSaveIndicatorState();
}

class _EditorSaveIndicatorState extends State<EditorSaveIndicator> {
  static const Duration _kSavingDelay = Duration(milliseconds: 300);
  static const Duration _kSavedDebounce = Duration(milliseconds: 350);
  static const Duration _kSavedHold = Duration(milliseconds: 1100);

  SaveStatus _lastStatus = SaveStatus.saved;
  bool _showSaving = false;
  bool _showSavedBrief = false;
  Timer? _savingDelayTimer;
  Timer? _savedDebounceTimer;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _lastStatus = widget.controller.saveStatusNotifier.value;
    _showSaving = _lastStatus == SaveStatus.saving;
    widget.controller.saveStatusNotifier.addListener(_onStatusChanged);
  }

  void _cancelTimers() {
    _savingDelayTimer?.cancel();
    _savingDelayTimer = null;
    _savedDebounceTimer?.cancel();
    _savedDebounceTimer = null;
    _hideTimer?.cancel();
    _hideTimer = null;
  }

  void _onStatusChanged() {
    if (!mounted) return;
    final next = widget.controller.saveStatusNotifier.value;
    if (next == _lastStatus) return;
    final prev = _lastStatus;
    _lastStatus = next;
    if (next == SaveStatus.saving) {
      _savedDebounceTimer?.cancel();
      _savedDebounceTimer = null;
      _hideTimer?.cancel();
      _hideTimer = null;
      _savingDelayTimer?.cancel();
      if (_showSavedBrief) {
        setState(() => _showSavedBrief = false);
      }
      if (!_showSaving) {
        _savingDelayTimer = Timer(_kSavingDelay, () {
          if (!mounted ||
              widget.controller.saveStatusNotifier.value != SaveStatus.saving) {
            return;
          }
          setState(() => _showSaving = true);
        });
      }
      return;
    }
    if (next == SaveStatus.saved) {
      _savingDelayTimer?.cancel();
      _savingDelayTimer = null;
      if (_showSaving) {
        setState(() => _showSaving = false);
      }
      if (prev == SaveStatus.saving) {
        _hideTimer?.cancel();
        _hideTimer = null;
        _savedDebounceTimer?.cancel();
        _savedDebounceTimer = Timer(_kSavedDebounce, () {
          if (!mounted ||
              widget.controller.saveStatusNotifier.value != SaveStatus.saved) {
            return;
          }
          setState(() => _showSavedBrief = true);
          _hideTimer?.cancel();
          _hideTimer = Timer(_kSavedHold, () {
            if (!mounted) return;
            setState(() => _showSavedBrief = false);
          });
        });
      }
      return;
    }
    // SaveStatus.failed: show immediately with zero debounce.
    _cancelTimers();
    setState(() {
      _showSaving = false;
      _showSavedBrief = false;
    });
  }

  @override
  void didUpdateWidget(covariant EditorSaveIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.saveStatusNotifier.removeListener(_onStatusChanged);
      widget.controller.saveStatusNotifier.addListener(_onStatusChanged);
      _cancelTimers();
      _lastStatus = widget.controller.saveStatusNotifier.value;
      _showSaving = _lastStatus == SaveStatus.saving;
      _showSavedBrief = false;
      return;
    }
    _onStatusChanged();
  }

  @override
  void dispose() {
    widget.controller.saveStatusNotifier.removeListener(_onStatusChanged);
    _cancelTimers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final status = widget.controller.saveStatusNotifier.value;
    final compact = widget.compact;
    final Widget content = switch (status) {
      SaveStatus.saved =>
        _showSavedBrief
            ? (compact
                  ? Tooltip(
                      key: const ValueKey('save-saved-compact'),
                      message: l10n.saveSaved,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        child: Icon(
                          Icons.check_circle_outline,
                          size: 16,
                          color: scheme.primary,
                        ),
                      ),
                    )
                  : Padding(
                      key: const ValueKey('save-saved'),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.check_circle_outline,
                            size: 15,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            l10n.saveSaved,
                            style: TextStyle(
                              fontSize: 11,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ))
            : const SizedBox.shrink(key: ValueKey('save-idle')),
      SaveStatus.saving =>
        _showSaving
            ? (compact
                  ? const Padding(
                      key: ValueKey('save-saving-compact'),
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 1.8),
                      ),
                    )
                  : Padding(
                      key: const ValueKey('save-saving'),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(strokeWidth: 1.6),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            l10n.saveSaving,
                            style: const TextStyle(fontSize: 11),
                          ),
                        ],
                      ),
                    ))
            : const SizedBox.shrink(key: ValueKey('save-idle')),
      SaveStatus.failed => IconButton(
        key: const ValueKey('save-failed'),
        tooltip: l10n.saveFailedBody,
        visualDensity: VisualDensity.compact,
        onPressed: widget.controller.retrySave,
        icon: Icon(Icons.error_outline, size: 20, color: scheme.error),
      ),
    };
    final reduced = MeowoMotion.reduce(context);
    return AnimatedSize(
      duration: reduced ? Duration.zero : MeowoMotion.exitFast,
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
            scale: Tween<double>(begin: 0.90, end: 1.0).animate(anim),
            child: child,
          ),
        ),
        child: content,
      ),
    );
  }
}

class SelectionBar extends StatelessWidget {
  const SelectionBar({super.key, required this.controller, required this.actions});

  final EditorController controller;
  final EditorScreenActions actions;

  Future<void> _openTextStyle(BuildContext context, TextElement element) async {
    if (controller.readOnly || controller.isDisposed) return;
    final pageId = controller.page?.id;
    if (pageId == null) return;
    final result = await showTextStyleDialog(
      context,
      initial: TextStyleSpec(
        fontSize: element.fontSize,
        lineHeight: element.lineHeight,
        color: element.color,
        align: element.align,
        opacity: element.opacity,
      ),
      previewMarkdown: element.markdown,
      previewWidth: element.w,
      previewHeight: element.h,
    );
    if (result == null ||
        !context.mounted ||
        controller.isDisposed ||
        controller.readOnly ||
        controller.page?.id != pageId ||
        controller.page?.elementById(element.id) is! TextElement) {
      return;
    }
    controller.updateTextElementStyle(
      element.id,
      fontSize: result.fontSize,
      lineHeight: result.lineHeight,
      color: result.color,
      align: result.align,
      opacity: result.opacity,
    );
  }

  PopupMenuItem<String> _arrangeItem({
    required String value,
    required String label,
    required IconData icon,
    required bool enabled,
  }) {
    return PopupMenuItem<String>(
      key: ValueKey('selection-arrange-$value'),
      value: value,
      enabled: enabled,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18),
          const SizedBox(width: 8),
          Flexible(child: Text(label)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final single = controller.singleSelectedElement;
    final count = controller.selectedIds.length;
    final canEdit = !controller.readOnly;
    final canAlign = canEdit && count >= 2;
    final canDistribute = canEdit && count >= 3;
    final canReorderLayers = canEdit && count >= 1;
    void onArrange(String value) {
      switch (value) {
        case 'alignLeft':
          controller.alignSelection(SelectionAlign.left);
        case 'alignHorizontalCenter':
          controller.alignSelection(SelectionAlign.centerHorizontal);
        case 'alignRight':
          controller.alignSelection(SelectionAlign.right);
        case 'alignTop':
          controller.alignSelection(SelectionAlign.top);
        case 'alignVerticalCenter':
          controller.alignSelection(SelectionAlign.centerVertical);
        case 'alignBottom':
          controller.alignSelection(SelectionAlign.bottom);
        case 'distributeHorizontal':
          controller.distributeSelection(horizontal: true);
        case 'distributeVertical':
          controller.distributeSelection(horizontal: false);
        case 'bringToFront':
          controller.bringSelectionToFront();
        case 'sendToBack':
          controller.sendSelectionToBack();
      }
    }

    Widget pillDivider() => Container(
      width: 1,
      height: 18,
      margin: const EdgeInsets.symmetric(horizontal: 4),
      color: MeowoSurface.dividerColor(scheme),
    );

    const iconConstraints = BoxConstraints(minWidth: 44, minHeight: 44);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Center(
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Material(
            key: const ValueKey('selection-bar'),
            color: MeowoSurface.cardColor(scheme).withValues(alpha: 0.96),
            elevation: 4,
            shadowColor: scheme.shadow.withValues(alpha: 0.16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(
                color: MeowoSurface.dividerColor(scheme),
                width: 0.85,
              ),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      l10n.selectedCount(count),
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.onPrimaryContainer,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (single is TextElement || single is ImageElement)
                    IconButton(
                      key: const ValueKey('selection-edit'),
                      tooltip: l10n.edit,
                      constraints: iconConstraints,
                      padding: EdgeInsets.zero,
                      onPressed: canEdit ? actions.onEditSelection : null,
                      icon: const Icon(Icons.edit_outlined, size: 19),
                    ),
                  if (single is TextElement) ...[
                    IconButton(
                      key: const ValueKey('selection-text-style'),
                      tooltip: l10n.textStyle,
                      constraints: iconConstraints,
                      padding: EdgeInsets.zero,
                      onPressed: canEdit
                          ? () => _openTextStyle(context, single)
                          : null,
                      icon: const Icon(Icons.text_format, size: 20),
                    ),
                    IconButton(
                      key: const ValueKey('selection-fit-text'),
                      tooltip: l10n.fitTextBox,
                      constraints: iconConstraints,
                      padding: EdgeInsets.zero,
                      onPressed: canEdit ? actions.onFitTextSelection : null,
                      icon: const Icon(Icons.fit_screen_outlined, size: 19),
                    ),
                  ],
                  if (single is AttachmentElement)
                    IconButton(
                      key: const ValueKey('selection-open-attachment'),
                      tooltip: l10n.attachmentOpen,
                      constraints: iconConstraints,
                      padding: EdgeInsets.zero,
                      onPressed: actions.onOpenSelectionAttachment,
                      icon: const Icon(Icons.open_in_new, size: 19),
                    ),
                  if (controller.hasSelectedStroke && canEdit) ...[
                    PopupMenuButton<Color>(
                      key: const ValueKey('selection-stroke-color'),
                      tooltip: l10n.recolorStrokes,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 168),
                      icon: const Icon(Icons.palette_outlined, size: 19),
                      onSelected: controller.recolorSelectedStrokes,
                      itemBuilder: (context) => [
                        for (final color in [
                          ...AppColors.penPalette.take(6),
                          ...AppColors.highlighterPalette.take(3),
                        ])
                          PopupMenuItem<Color>(
                            value: color,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 18,
                                  height: 18,
                                  decoration: BoxDecoration(
                                    color: color,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: scheme.outline,
                                      width: 1,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(localizedColorName(l10n, color)),
                              ],
                            ),
                          ),
                      ],
                    ),
                    PopupMenuButton<String>(
                      key: const ValueKey('selection-stroke-style'),
                      tooltip: l10n.strokeStyle,
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.brush_outlined, size: 19),
                      onSelected: (value) {
                        switch (value) {
                          case 'ballpoint':
                            controller.setSelectedStrokesBrush(BrushKind.ballpoint);
                          case 'fountain':
                            controller.setSelectedStrokesBrush(BrushKind.fountain);
                          case 'brush':
                            controller.setSelectedStrokesBrush(BrushKind.brush);
                          case 'marker':
                            controller.setSelectedStrokesBrush(BrushKind.marker);
                          case 'pencil':
                            controller.setSelectedStrokesBrush(BrushKind.pencil);
                          case 'dashed':
                            controller.setSelectedStrokesBrush(BrushKind.dashed);
                          case 'tape':
                            controller.setSelectedStrokesBrush(BrushKind.tape);
                          case 'w15':
                            controller.setSelectedStrokesWidth(1.5);
                          case 'w25':
                            controller.setSelectedStrokesWidth(2.5);
                          case 'w50':
                            controller.setSelectedStrokesWidth(5.0);
                          case 'w80':
                            controller.setSelectedStrokesWidth(8.0);
                          case 'toShape':
                            controller.convertSelectedStrokesToShapes();
                          case 'saveStamp':
                            unawaited(
                              _promptSaveSelectionAsStamp(context, controller),
                            );
                        }
                      },
                      itemBuilder: (context) => [
                        PopupMenuItem(value: 'ballpoint', child: Text(l10n.brushBallpoint)),
                        PopupMenuItem(value: 'fountain', child: Text(l10n.brushFountain)),
                        PopupMenuItem(value: 'brush', child: Text(l10n.brushCalligraphy)),
                        PopupMenuItem(value: 'marker', child: Text(l10n.brushMarker)),
                        PopupMenuItem(value: 'pencil', child: Text(l10n.brushPencil)),
                        PopupMenuItem(value: 'dashed', child: Text(l10n.brushDashed)),
                        PopupMenuItem(value: 'tape', child: Text(l10n.brushTape)),
                        const PopupMenuDivider(),
                        const PopupMenuItem(value: 'w15', child: Text('1.5 pt')),
                        const PopupMenuItem(value: 'w25', child: Text('2.5 pt')),
                        const PopupMenuItem(value: 'w50', child: Text('5.0 pt')),
                        const PopupMenuItem(value: 'w80', child: Text('8.0 pt')),
                        const PopupMenuDivider(),
                        PopupMenuItem(
                          key: const ValueKey('selection-convert-shape'),
                          value: 'toShape',
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.auto_fix_high, size: 17),
                              const SizedBox(width: 8),
                              Text(l10n.convertToShape),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          key: const ValueKey('selection-save-stamp'),
                          value: 'saveStamp',
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.auto_awesome_outlined, size: 17),
                              const SizedBox(width: 8),
                              Text(l10n.stampSaveSelection),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                  pillDivider(),
                  IconButton(
                    tooltip: l10n.copy,
                    constraints: iconConstraints,
                    padding: EdgeInsets.zero,
                    onPressed: controller.copySelection,
                    icon: const Icon(Icons.copy_all_outlined, size: 19),
                  ),
                  if (controller.canPaste && !controller.readOnly)
                    IconButton(
                      tooltip: l10n.paste,
                      constraints: iconConstraints,
                      padding: EdgeInsets.zero,
                      onPressed: controller.pasteClipboard,
                      icon: const Icon(Icons.content_paste_outlined, size: 19),
                    ),
                  IconButton(
                    tooltip: l10n.delete,
                    constraints: iconConstraints,
                    padding: EdgeInsets.zero,
                    onPressed:
                        controller.readOnly ? null : controller.deleteSelection,
                    icon: Icon(
                      Icons.delete_outline,
                      size: 19,
                      color: controller.readOnly ? null : scheme.error,
                    ),
                  ),
                  pillDivider(),
                  if (controller.tool == EditorTool.select)
                    IconButton(
                      tooltip: controller.lassoRectangle
                          ? l10n.selectLasso
                          : l10n.selectRect,
                      constraints: iconConstraints,
                      padding: EdgeInsets.zero,
                      onPressed: actions.onToggleLassoRectangle,
                      icon: Icon(
                        controller.lassoRectangle
                            ? Icons.gesture
                            : Icons.crop_square,
                        size: 19,
                      ),
                    ),
                  PopupMenuButton<String>(
                    key: const ValueKey('selection-arrange'),
                    tooltip: l10n.arrangeSelection,
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.tune, size: 19),
                    onSelected: onArrange,
                    itemBuilder: (context) => [
                      _arrangeItem(
                        value: 'alignLeft',
                        label: l10n.alignLeft,
                        icon: Icons.align_horizontal_left,
                        enabled: canAlign,
                      ),
                      _arrangeItem(
                        value: 'alignHorizontalCenter',
                        label: l10n.alignHorizontalCenter,
                        icon: Icons.align_horizontal_center,
                        enabled: canAlign,
                      ),
                      _arrangeItem(
                        value: 'alignRight',
                        label: l10n.alignRight,
                        icon: Icons.align_horizontal_right,
                        enabled: canAlign,
                      ),
                      _arrangeItem(
                        value: 'alignTop',
                        label: l10n.alignTop,
                        icon: Icons.align_vertical_top,
                        enabled: canAlign,
                      ),
                      _arrangeItem(
                        value: 'alignVerticalCenter',
                        label: l10n.alignVerticalCenter,
                        icon: Icons.align_vertical_center,
                        enabled: canAlign,
                      ),
                      _arrangeItem(
                        value: 'alignBottom',
                        label: l10n.alignBottom,
                        icon: Icons.align_vertical_bottom,
                        enabled: canAlign,
                      ),
                      const PopupMenuDivider(),
                      _arrangeItem(
                        value: 'distributeHorizontal',
                        label: l10n.distributeHorizontally,
                        icon: Icons.horizontal_distribute,
                        enabled: canDistribute,
                      ),
                      _arrangeItem(
                        value: 'distributeVertical',
                        label: l10n.distributeVertically,
                        icon: Icons.vertical_distribute,
                        enabled: canDistribute,
                      ),
                      const PopupMenuDivider(),
                      _arrangeItem(
                        value: 'bringToFront',
                        label: l10n.bringToFront,
                        icon: Icons.flip_to_front,
                        enabled: canReorderLayers,
                      ),
                      _arrangeItem(
                        value: 'sendToBack',
                        label: l10n.sendToBack,
                        icon: Icons.flip_to_back,
                        enabled: canReorderLayers,
                      ),
                    ],
                  ),
                  IconButton(
                    tooltip: l10n.clearSelection,
                    constraints: iconConstraints,
                    padding: EdgeInsets.zero,
                    onPressed: controller.clearSelection,
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class TextSelectionBar extends StatelessWidget {
  const TextSelectionBar({
    super.key,
    required this.controller,
    required this.onCopy,
    required this.onClear,
    this.onHighlight,
    this.onHighlightColor,
    this.onCapture,
  });

  final EditorController controller;
  final VoidCallback onCopy;
  final VoidCallback onClear;
  final VoidCallback? onHighlight;
  final ValueChanged<Color>? onHighlightColor;
  final VoidCallback? onCapture;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final preview = controller.selectedText.replaceAll(RegExp(r'\s+'), ' ').trim();
    final canHighlight = controller.selectedTextQuads.isNotEmpty;
    final hasText = preview.isNotEmpty;
    final quickColors = AppColors.highlighterPalette.take(4).toList(growable: false);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680, minHeight: 46),
      child: DecoratedBox(
        decoration: MeowoSurface.floatingGlassDecoration(
          context,
          radius: 24,
          lightAlpha: 0.97,
          darkAlpha: 0.94,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Material(
            key: const ValueKey('text-selection-bar'),
            type: MaterialType.transparency,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsetsDirectional.only(
                      start: 10,
                      end: 2,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 136),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Text(
                              preview,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        if (!controller.readOnly && onHighlightColor != null)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (var i = 0; i < quickColors.length; i++)
                                Tooltip(
                                  message: l10n.readerHighlightSelection,
                                  child: InkWell(
                                    key: i == 0
                                        ? const ValueKey(
                                            'text-selection-highlight',
                                          )
                                        : ValueKey('text-selection-hl-$i'),
                                    customBorder: const CircleBorder(),
                                    onTap: canHighlight
                                        ? () {
                                            unawaited(
                                              HapticFeedback.selectionClick(),
                                            );
                                            onHighlightColor!(quickColors[i]);
                                          }
                                        : null,
                                    child: Padding(
                                      padding: const EdgeInsets.all(6),
                                      child: Opacity(
                                        opacity: canHighlight ? 1.0 : 0.35,
                                        child: Container(
                                          width: 20,
                                          height: 20,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: quickColors[i],
                                            border: Border.all(
                                              color: scheme.onSurface
                                                  .withValues(alpha: 0.25),
                                              width: 1.2,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          )
                        else if (!controller.readOnly && onHighlight != null)
                          IconButton(
                            key: const ValueKey('text-selection-highlight'),
                            tooltip: l10n.readerHighlightSelection,
                            onPressed: canHighlight ? onHighlight : null,
                            icon: const Icon(
                              Icons.border_color_outlined,
                              size: 19,
                            ),
                          ),
                        if (!controller.readOnly && onCapture != null) ...[
                          SizedBox(
                            height: 20,
                            child: VerticalDivider(
                              width: 10,
                              thickness: 0.8,
                              color: MeowoSurface.dividerColor(scheme),
                            ),
                          ),
                          IconButton(
                            key: const ValueKey('text-selection-capture'),
                            tooltip: l10n.captureSelection,
                            visualDensity: VisualDensity.compact,
                            onPressed: hasText ? onCapture : null,
                            icon: const Icon(
                              Icons.library_add_outlined,
                              size: 19,
                            ),
                          ),
                        ],
                        IconButton(
                          key: const ValueKey('text-selection-copy'),
                          tooltip: l10n.copy,
                          visualDensity: VisualDensity.compact,
                          onPressed: controller.selectedText.isEmpty
                              ? null
                              : onCopy,
                          icon: const Icon(Icons.copy_all_outlined, size: 19),
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('text-selection-clear'),
                  tooltip: l10n.clearSelection,
                  visualDensity: VisualDensity.compact,
                  onPressed: onClear,
                  icon: const Icon(Icons.close, size: 19),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class EditorBottomBar extends StatelessWidget {
  const EditorBottomBar({
    super.key,
    required this.controller,
    required this.actions,
    required this.zoomNotifier,
    this.floatingOverlay = false,
  });

  final EditorController controller;
  final EditorScreenActions actions;
  final ValueNotifier<double> zoomNotifier;
  final bool floatingOverlay;

  Future<void> _openBodyStyle(BuildContext context) async {
    final page = controller.page;
    final body = page?.body;
    if (page == null || body == null || controller.readOnly || controller.isDisposed) {
      return;
    }
    final pageId = page.id;
    final l10n = context.l10n;
    final result = await showTextStyleDialog(
      context,
      title: l10n.bodyTextStyle,
      initial: TextStyleSpec(
        fontSize: body.fontSize,
        lineHeight: body.lineHeight,
        color: body.color,
        align: body.align,
        opacity: body.opacity,
      ),
      previewMarkdown: body.markdown,
      previewWidth: body.w,
      previewHeight: body.h,
    );
    if (result == null ||
        !context.mounted ||
        controller.isDisposed ||
        controller.readOnly ||
        controller.page?.id != pageId ||
        controller.page?.body == null) {
      return;
    }
    controller.updateBodyStyle(
      fontSize: result.fontSize,
      lineHeight: result.lineHeight,
      color: result.color,
      align: result.align,
      opacity: result.opacity,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final infinite = controller.kind == DocumentKind.infinite;
    final activeWidthText = '${controller.activeWidth.toStringAsFixed(1)} pt';
    final wideDock = MediaQuery.sizeOf(context).width >= 760;

    Widget compactIcon({
      Key? key,
      required String tooltip,
      required IconData icon,
      Color? color,
      required VoidCallback? onPressed,
    }) {
      return IconButton(
        key: key,
        tooltip: tooltip,
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
        onPressed: onPressed,
        icon: Icon(icon, size: 19, color: color),
      );
    }

    Widget buildPageMoreMenu() {
      return PopupMenuButton<String>(
        tooltip: l10n.more,
        icon: const Icon(Icons.more_horiz, size: 19),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
        onSelected: (value) {
          switch (value) {
            case 'add':
              actions.onAddPage();
            case 'duplicate':
              actions.onDuplicatePage();
            case 'background':
              actions.onPickPageBackground();
            case 'delete':
              actions.onDeletePage();
            case 'fit':
              actions.onFitPage();
          }
        },
        itemBuilder: (context) => [
          PopupMenuItem(
            value: 'add',
            enabled: !controller.readOnly,
            child: Text(l10n.addPage),
          ),
          PopupMenuItem(
            value: 'duplicate',
            enabled: !controller.readOnly && !controller.isBookSourcePage,
            child: Text(l10n.duplicatePage),
          ),
          PopupMenuItem(
            value: 'background',
            key: const ValueKey('page-more-background'),
            enabled: !controller.readOnly && !controller.isBookSourcePage,
            child: Text(l10n.pageBackground),
          ),
          PopupMenuItem(
            value: 'delete',
            enabled:
                !controller.readOnly &&
                controller.pages.length > 1 &&
                !controller.isBookSourcePage,
            child: Text(l10n.deletePage),
          ),
          const PopupMenuDivider(),
          PopupMenuItem(value: 'fit', child: Text(l10n.fitPage)),
        ],
      );
    }

    Widget buildToolRow() {
      final reduced = MeowoMotion.reduce(context);
      final showSplitBadges =
          !controller.readOnly &&
          !controller.readerMode &&
          controller.fingerTool != controller.stylusTool;
      final fingerTool = controller.fingerTool;
      final stylusTool = controller.stylusTool;
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.fromLTRB(
          wideDock ? 12 : 8,
          2,
          wideDock ? 12 : 20,
          2,
        ),
        child: ClipRect(
          child: AnimatedSize(
            duration: reduced ? Duration.zero : MeowoMotion.enterFast,
            reverseDuration: reduced ? Duration.zero : MeowoMotion.exitFast,
            curve: MeowoMotion.standard,
            alignment: AlignmentDirectional.centerStart,
            child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListenableBuilder(
                listenable: controller.brushState,
                builder: (context, _) => _PhysicalToolButton(
                  key: const ValueKey('tool-pen'),
                  kind: PhysicalToolKind.pen,
                  label: l10n.toolPen,
                  selected: controller.tool == EditorTool.pen,
                  fingerAssigned: showSplitBadges && fingerTool == EditorTool.pen,
                  stylusAssigned: showSplitBadges && stylusTool == EditorTool.pen,
                  enabled: !controller.readOnly,
                  inkColor: controller.penColor,
                  brushKind: controller.brushState.penBrush,
                  onTap: (inputKind) {
                    final currentForInput = inputKind == null
                        ? controller.tool
                        : controller.effectiveToolForPointer(inputKind);
                    if (currentForInput == EditorTool.pen &&
                        controller.tool == EditorTool.pen) {
                      unawaited(_showQuickBrushSheet(context, controller));
                    } else {
                      controller.setTool(EditorTool.pen, inputKind: inputKind);
                    }
                  },
                ),
              ),
              _PhysicalToolButton(
                key: const ValueKey('tool-highlighter'),
                kind: PhysicalToolKind.highlighter,
                label: l10n.toolHighlighter,
                selected: controller.tool == EditorTool.highlighter,
                fingerAssigned:
                    showSplitBadges && fingerTool == EditorTool.highlighter,
                stylusAssigned:
                    showSplitBadges && stylusTool == EditorTool.highlighter,
                enabled: !controller.readOnly,
                inkColor: controller.highlighterColor,
                onTap: (inputKind) {
                  final currentForInput = inputKind == null
                      ? controller.tool
                      : controller.effectiveToolForPointer(inputKind);
                  if (currentForInput == EditorTool.highlighter &&
                      controller.tool == EditorTool.highlighter) {
                    unawaited(_showQuickBrushSheet(context, controller));
                  } else {
                    controller.setTool(
                      EditorTool.highlighter,
                      inputKind: inputKind,
                    );
                  }
                },
              ),
              _PhysicalToolButton(
                key: const ValueKey('tool-eraser'),
                kind: PhysicalToolKind.eraser,
                label: l10n.toolEraser,
                selected: controller.tool == EditorTool.eraser,
                fingerAssigned:
                    showSplitBadges && fingerTool == EditorTool.eraser,
                stylusAssigned:
                    showSplitBadges && stylusTool == EditorTool.eraser,
                enabled: !controller.readOnly,
                inkColor: scheme.primary,
                onTap: (inputKind) =>
                    controller.setTool(EditorTool.eraser, inputKind: inputKind),
              ),
                      // Put active ink quick colors & brush width right next to
                      // Pen/Highlighter so they are 1-tap reachable on narrow
                      // phones without horizontal scrolling!
                      if ((controller.tool == EditorTool.pen ||
                              controller.tool == EditorTool.highlighter) &&
                          !controller.readOnly) ...[
                        const SizedBox(height: 22, child: VerticalDivider(width: 12)),
                        for (final quickColor in _quickBrushColors(controller))
                          _QuickColorDot(
                            color: quickColor,
                            selected:
                                quickColor.toARGB32() ==
                                controller.activeColor.toARGB32(),
                            enabled: !controller.readOnly,
                            label: localizedColorName(l10n, quickColor),
                            onTap: () => controller.setActiveColor(quickColor),
                          ),
                        Semantics(
                          button: true,
                          enabled: !controller.readOnly,
                          label: l10n.strokeWidth,
                          value: activeWidthText,
                          onTap: controller.readOnly ? null : actions.onPickWidth,
                          child: ExcludeSemantics(
                            child: Tooltip(
                              message: l10n.strokeWidth,
                              excludeFromSemantics: true,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 2),
                                child: Material(
                                  color: scheme.surfaceContainerLow,
                                  borderRadius: BorderRadius.circular(10),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: controller.readOnly
                                        ? null
                                        : actions.onPickWidth,
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        minWidth: 44,
                                        minHeight: 44,
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.line_weight,
                                              size: 15,
                                              color: scheme.onSurfaceVariant,
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              activeWidthText,
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: scheme.onSurface,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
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
                          ),
                        ),
                        const SizedBox(height: 22, child: VerticalDivider(width: 12)),
                      ],
                      _ToolButton(
                        icon: Icons.highlight_alt,
                        label: l10n.toolSelect,
                        selected: controller.tool == EditorTool.select,
                        fingerAssigned:
                            showSplitBadges && fingerTool == EditorTool.select,
                        stylusAssigned:
                            showSplitBadges && stylusTool == EditorTool.select,
                        onTap: (inputKind) => controller.setTool(
                          EditorTool.select,
                          inputKind: inputKind,
                        ),
                      ),
                      _ToolButton(
                        icon: Icons.text_fields,
                        label: l10n.toolTextSelect,
                        selected: controller.tool == EditorTool.textSelect,
                        fingerAssigned: showSplitBadges &&
                            fingerTool == EditorTool.textSelect,
                        stylusAssigned: showSplitBadges &&
                            stylusTool == EditorTool.textSelect,
                        onTap: (inputKind) => controller.setTool(
                          EditorTool.textSelect,
                          inputKind: inputKind,
                        ),
                      ),
                      _ToolButton(
                        icon: Icons.pan_tool_outlined,
                        label: l10n.toolHand,
                        selected: controller.tool == EditorTool.hand,
                        fingerAssigned:
                            showSplitBadges && fingerTool == EditorTool.hand,
                        stylusAssigned:
                            showSplitBadges && stylusTool == EditorTool.hand,
                        onTap: (inputKind) => controller.setTool(
                          EditorTool.hand,
                          inputKind: inputKind,
                        ),
                      ),
                      _ToolButton(
                        icon: Icons.category_outlined,
                        label: l10n.toolShape,
                        selected: controller.tool == EditorTool.shape,
                        fingerAssigned:
                            showSplitBadges && fingerTool == EditorTool.shape,
                        stylusAssigned:
                            showSplitBadges && stylusTool == EditorTool.shape,
                        enabled: !controller.readOnly,
                        onTap: (inputKind) => controller.setTool(
                          EditorTool.shape,
                          inputKind: inputKind,
                        ),
                      ),
                      _ToolButton(
                        key: const ValueKey('tool-laser'),
                        icon: Icons.flare_rounded,
                        label: l10n.toolLaser,
                        selected: controller.tool == EditorTool.laser,
                        fingerAssigned:
                            showSplitBadges && fingerTool == EditorTool.laser,
                        stylusAssigned:
                            showSplitBadges && stylusTool == EditorTool.laser,
                        onTap: (inputKind) => controller.setTool(
                          EditorTool.laser,
                          inputKind: inputKind,
                        ),
                      ),
                      if (!infinite && !controller.readOnly)
                        ListenableBuilder(
                          listenable: controller.brushState,
                          builder: (context, _) => _ToolButton(
                            key: const ValueKey('tool-zoom-window'),
                            icon: Icons.zoom_in_map_outlined,
                            label: l10n.zoomWindow,
                            selected: controller.brushState.zoomWindowOpen,
                            onTap: (_) {
                              final page = controller.page;
                              controller.brushState.toggleZoomWindow(
                                pageSize: page == null
                                    ? null
                                    : Size(page.width, page.height),
                              );
                            },
                          ),
                        ),
                      if (controller.tool == EditorTool.shape ||
                          controller.tool == EditorTool.pen ||
                          controller.tool == EditorTool.highlighter ||
                          controller.tool == EditorTool.eraser ||
                          controller.tool == EditorTool.select)
                        const SizedBox(
                          height: 22,
                          child: VerticalDivider(width: 18),
                        ),
                    if (controller.tool == EditorTool.shape) ...[
                      IconButton(
                        key: const ValueKey('shape-stamps-button'),
                        tooltip: l10n.stampsTitle,
                        onPressed: controller.readOnly
                            ? null
                            : () {
                                if (actions.onOpenStamps != null) {
                                  actions.onOpenStamps!();
                                } else {
                                  unawaited(
                                    showVectorStampTray(context, controller),
                                  );
                                }
                              },
                        icon: const Icon(Icons.auto_awesome_outlined, size: 20),
                      ),
                      ListenableBuilder(
                        listenable: controller.brushState,
                        builder: (context, _) => IconButton(
                          key: const ValueKey('shape-ruler-button'),
                          tooltip: controller.brushState.rulerOpen
                              ? l10n.rulerHide
                              : l10n.toolRuler,
                          color: controller.brushState.rulerOpen
                              ? scheme.primary
                              : null,
                          onPressed: controller.readOnly
                              ? null
                              : () {
                                  if (actions.onToggleRuler != null) {
                                    actions.onToggleRuler!();
                                  } else {
                                    controller.brushState.toggleRuler();
                                  }
                                },
                          icon: const Icon(Icons.straighten_rounded, size: 20),
                        ),
                      ),
                      PopupMenuButton<String>(
                        key: const ValueKey('shape-kind-menu'),
                        tooltip: l10n.shapeKind,
                        padding: EdgeInsets.zero,
                        icon: Icon(_shapeKindIcon(controller.shapeKind), size: 20),
                        onSelected: (value) {
                          switch (value) {
                            case 'line':
                              controller.setShapeKind(ShapeKind.line);
                            case 'arrow':
                              controller.setShapeKind(ShapeKind.arrow);
                            case 'doubleArrow':
                              controller.setShapeKind(ShapeKind.doubleArrow);
                            case 'rectangle':
                              controller.setShapeKind(ShapeKind.rectangle);
                            case 'roundedRect':
                              controller.setShapeKind(ShapeKind.roundedRect);
                            case 'ellipse':
                              controller.setShapeKind(ShapeKind.ellipse);
                            case 'diamond':
                              controller.setShapeKind(ShapeKind.diamond);
                            case 'triangle':
                              controller.setShapeKind(ShapeKind.triangle);
                          }
                        },
                        itemBuilder: (context) => [
                          CheckedPopupMenuItem<String>(
                            key: const ValueKey('shape-kind-line'),
                            value: 'line',
                            checked: controller.shapeKind == ShapeKind.line,
                            child: Text(l10n.shapeLine),
                          ),
                          CheckedPopupMenuItem<String>(
                            key: const ValueKey('shape-kind-arrow'),
                            value: 'arrow',
                            checked: controller.shapeKind == ShapeKind.arrow,
                            child: Text(l10n.shapeArrow),
                          ),
                          CheckedPopupMenuItem<String>(
                            key: const ValueKey('shape-kind-doubleArrow'),
                            value: 'doubleArrow',
                            checked:
                                controller.shapeKind == ShapeKind.doubleArrow,
                            child: Text(l10n.shapeDoubleArrow),
                          ),
                          CheckedPopupMenuItem<String>(
                            key: const ValueKey('shape-kind-rectangle'),
                            value: 'rectangle',
                            checked: controller.shapeKind == ShapeKind.rectangle,
                            child: Text(l10n.shapeRectangle),
                          ),
                          CheckedPopupMenuItem<String>(
                            key: const ValueKey('shape-kind-roundedRect'),
                            value: 'roundedRect',
                            checked:
                                controller.shapeKind == ShapeKind.roundedRect,
                            child: Text(l10n.shapeRoundedRect),
                          ),
                          CheckedPopupMenuItem<String>(
                            key: const ValueKey('shape-kind-ellipse'),
                            value: 'ellipse',
                            checked: controller.shapeKind == ShapeKind.ellipse,
                            child: Text(l10n.shapeEllipse),
                          ),
                          CheckedPopupMenuItem<String>(
                            key: const ValueKey('shape-kind-diamond'),
                            value: 'diamond',
                            checked: controller.shapeKind == ShapeKind.diamond,
                            child: Text(l10n.shapeDiamond),
                          ),
                          CheckedPopupMenuItem<String>(
                            key: const ValueKey('shape-kind-triangle'),
                            value: 'triangle',
                            checked: controller.shapeKind == ShapeKind.triangle,
                            child: Text(l10n.shapeTriangle),
                          ),
                        ],
                      ),
                      Semantics(
                        button: true,
                        enabled: !controller.readOnly,
                        label: l10n.penColor,
                        value: localizedColorName(l10n, controller.penColor),
                        onTap: controller.readOnly ? null : actions.onPickColor,
                        child: ExcludeSemantics(
                          child: Tooltip(
                            message: l10n.penColor,
                            excludeFromSemantics: true,
                            child: InkWell(
                              key: const ValueKey('shape-color-button'),
                              borderRadius: BorderRadius.circular(22),
                              onTap: controller.readOnly ? null : actions.onPickColor,
                              child: SizedBox(
                                width: 44,
                                height: 44,
                                child: Center(
                                  child: Container(
                                    width: 26,
                                    height: 26,
                                    decoration: BoxDecoration(
                                      color: controller.penColor,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: scheme.outline,
                                        width: 1.4,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      for (final quickColor in _quickBrushColors(controller))
                        _QuickColorDot(
                          color: quickColor,
                          selected:
                              quickColor.toARGB32() ==
                              controller.activeColor.toARGB32(),
                          enabled: !controller.readOnly,
                          label: localizedColorName(l10n, quickColor),
                          onTap: () => controller.setActiveColor(quickColor),
                        ),
                      Semantics(
                        button: true,
                        enabled: !controller.readOnly,
                        label: l10n.strokeWidth,
                        value: activeWidthText,
                        onTap: controller.readOnly ? null : actions.onPickWidth,
                        child: ExcludeSemantics(
                          child: Tooltip(
                            message: l10n.strokeWidth,
                            excludeFromSemantics: true,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 44),
                              child: TextButton.icon(
                                key: const ValueKey('shape-width-button'),
                                onPressed: controller.readOnly ? null : actions.onPickWidth,
                                icon: const Icon(Icons.line_weight, size: 17),
                                label: Text(activeWidthText),
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  minimumSize: const Size(0, 44),
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (controller.tool == EditorTool.pen ||
                        controller.tool == EditorTool.highlighter) ...[
                      if (controller.tool == EditorTool.pen)
                        ListenableBuilder(
                          listenable: controller.brushState,
                          builder: (context, _) {
                            final currentBrush = controller.brushState.penBrush;
                            return PopupMenuButton<BrushKind>(
                              key: const ValueKey('pen-brush-kind'),
                              tooltip: l10n.brushKind,
                              padding: EdgeInsets.zero,
                              icon: Icon(_brushKindIcon(currentBrush), size: 20),
                              onSelected: controller.brushState.setPenBrush,
                              itemBuilder: (context) => [
                                CheckedPopupMenuItem(
                                  key: const ValueKey('brush-kind-ballpoint'),
                                  value: BrushKind.ballpoint,
                                  checked: currentBrush == BrushKind.ballpoint,
                                  child: Text(l10n.brushBallpoint),
                                ),
                                CheckedPopupMenuItem(
                                  key: const ValueKey('brush-kind-fountain'),
                                  value: BrushKind.fountain,
                                  checked: currentBrush == BrushKind.fountain,
                                  child: Text(l10n.brushFountain),
                                ),
                                CheckedPopupMenuItem(
                                  key: const ValueKey('brush-kind-brush'),
                                  value: BrushKind.brush,
                                  checked: currentBrush == BrushKind.brush,
                                  child: Text(l10n.brushCalligraphy),
                                ),
                                CheckedPopupMenuItem(
                                  key: const ValueKey('brush-kind-marker'),
                                  value: BrushKind.marker,
                                  checked: currentBrush == BrushKind.marker,
                                  child: Text(l10n.brushMarker),
                                ),
                                CheckedPopupMenuItem(
                                  key: const ValueKey('brush-kind-pencil'),
                                  value: BrushKind.pencil,
                                  checked: currentBrush == BrushKind.pencil,
                                  child: Text(l10n.brushPencil),
                                ),
                                CheckedPopupMenuItem(
                                  key: const ValueKey('brush-kind-dashed'),
                                  value: BrushKind.dashed,
                                  checked: currentBrush == BrushKind.dashed,
                                  child: Text(l10n.brushDashed),
                                ),
                                CheckedPopupMenuItem(
                                  key: const ValueKey('brush-kind-tape'),
                                  value: BrushKind.tape,
                                  checked: currentBrush == BrushKind.tape,
                                  child: Text(l10n.brushTape),
                                ),
                              ],
                            );
                          },
                        ),
                      Semantics(
                        button: true,
                        enabled: !controller.readOnly,
                        label: l10n.penColor,
                        value: localizedColorName(l10n, controller.activeColor),
                        onTap: controller.readOnly ? null : actions.onPickColor,
                        child: ExcludeSemantics(
                          child: Tooltip(
                            message: l10n.penColor,
                            excludeFromSemantics: true,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(22),
                              onTap: controller.readOnly ? null : actions.onPickColor,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minWidth: 44,
                                  minHeight: 44,
                                ),
                                child: Center(
                                  child: Container(
                                    width: 26,
                                    height: 26,
                                    decoration: BoxDecoration(
                                      color: controller.activeColor,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: scheme.outline,
                                        width: 1.4,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (controller.readOnly) ...[
                        for (final quickColor in _quickBrushColors(controller))
                          _QuickColorDot(
                            color: quickColor,
                            selected:
                                quickColor.toARGB32() ==
                                controller.activeColor.toARGB32(),
                            enabled: false,
                            label: localizedColorName(l10n, quickColor),
                            onTap: () {},
                          ),
                        Semantics(
                          button: true,
                          enabled: false,
                          label: l10n.strokeWidth,
                          value: activeWidthText,
                          child: ExcludeSemantics(
                            child: Tooltip(
                              message: l10n.strokeWidth,
                              excludeFromSemantics: true,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(minHeight: 44),
                                child: TextButton.icon(
                                  onPressed: null,
                                  icon: const Icon(Icons.line_weight, size: 17),
                                  label: Text(activeWidthText),
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    minimumSize: const Size(0, 44),
                                    padding: const EdgeInsets.symmetric(horizontal: 8),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                      IconButton(
                        tooltip: l10n.pressureCurve,
                        visualDensity: VisualDensity.compact,
                        onPressed: controller.readOnly ? null : actions.onPickPressureCurve,
                        icon: const Icon(Icons.show_chart, size: 20),
                      ),
                    ],
                    if (controller.tool == EditorTool.eraser)
                      PopupMenuButton<String>(
                        key: const ValueKey('eraser-options-menu'),
                        tooltip: l10n.toolEraser,
                        icon: const Icon(Icons.tune, size: 20),
                        padding: EdgeInsets.zero,
                        onSelected: (value) {
                          switch (value) {
                            case 'pixel':
                              controller.setEraserMode(EraserMode.pixel);
                            case 'stroke':
                              controller.setEraserMode(EraserMode.stroke);
                            case 'layer':
                              controller.setEraseAllLayers(false);
                            case 'all':
                              controller.setEraseAllLayers(true);
                            case 'highlighterOnly':
                              controller.setEraserHighlighterOnly(
                                !controller.eraserHighlighterOnly,
                              );
                            case 'sizeSmall':
                              controller.setEraserRadius(8.0);
                            case 'sizeMedium':
                              controller.setEraserRadius(14.0);
                            case 'sizeLarge':
                              controller.setEraserRadius(24.0);
                          }
                        },
                        itemBuilder: (context) => [
                          CheckedPopupMenuItem(
                            value: 'pixel',
                            checked: controller.eraserMode == EraserMode.pixel,
                            child: Text(l10n.eraserPixel),
                          ),
                          CheckedPopupMenuItem(
                            value: 'stroke',
                            checked: controller.eraserMode == EraserMode.stroke,
                            child: Text(l10n.eraserStroke),
                          ),
                          CheckedPopupMenuItem(
                            key: const ValueKey('eraser-highlighter-only'),
                            value: 'highlighterOnly',
                            checked: controller.eraserHighlighterOnly,
                            child: Text(l10n.eraserHighlighterOnly),
                          ),
                          const PopupMenuDivider(),
                          CheckedPopupMenuItem(
                            key: const ValueKey('eraser-size-small'),
                            value: 'sizeSmall',
                            checked: controller.eraserRadius <= 10.0,
                            child: Text(l10n.eraserSizeSmall),
                          ),
                          CheckedPopupMenuItem(
                            key: const ValueKey('eraser-size-medium'),
                            value: 'sizeMedium',
                            checked:
                                controller.eraserRadius > 10.0 &&
                                controller.eraserRadius <= 18.0,
                            child: Text(l10n.eraserSizeMedium),
                          ),
                          CheckedPopupMenuItem(
                            key: const ValueKey('eraser-size-large'),
                            value: 'sizeLarge',
                            checked: controller.eraserRadius > 18.0,
                            child: Text(l10n.eraserSizeLarge),
                          ),
                          const PopupMenuDivider(),
                          CheckedPopupMenuItem(
                            value: 'layer',
                            checked: !controller.eraseAllLayers,
                            child: Text(l10n.eraserScopeLayer),
                          ),
                          CheckedPopupMenuItem(
                            value: 'all',
                            checked: controller.eraseAllLayers,
                            child: Text(l10n.eraserScopeAll),
                          ),
                        ],
                      ),
                    if (controller.tool == EditorTool.select) ...[
                      Tooltip(
                        message: controller.lassoRectangle ? l10n.selectLasso : l10n.selectRect,
                        child: SizedBox(
                          width: 44,
                          height: 44,
                          child: IconButton(
                            padding: EdgeInsets.zero,
                            onPressed: actions.onToggleLassoRectangle,
                            icon: Icon(
                              controller.lassoRectangle ? Icons.gesture : Icons.crop_square,
                              size: 20,
                            ),
                          ),
                        ),
                      ),
                      Semantics(
                        button: true,
                        enabled: true,
                        toggled: controller.additiveSelection,
                        selected: controller.additiveSelection,
                        label: l10n.additiveSelection,
                        child: Tooltip(
                          message: l10n.additiveSelection,
                          excludeFromSemantics: true,
                          child: SizedBox(
                            width: 44,
                            height: 44,
                            child: IconButton(
                              key: const ValueKey('selection-additive'),
                              padding: EdgeInsets.zero,
                              isSelected: controller.additiveSelection,
                              style: IconButton.styleFrom(
                                backgroundColor: controller.additiveSelection
                                    ? scheme.secondaryContainer
                                    : null,
                              ),
                              onPressed: () => controller.setAdditiveSelection(
                                !controller.additiveSelection,
                              ),
                              icon: const Icon(Icons.library_add_check_outlined, size: 20),
                            ),
                          ),
                        ),
                      ),
                      Semantics(
                        button: true,
                        enabled: true,
                        label: l10n.selectAll,
                        child: Tooltip(
                          message: l10n.selectAll,
                          excludeFromSemantics: true,
                          child: SizedBox(
                            width: 44,
                            height: 44,
                            child: IconButton(
                              key: const ValueKey('select-all'),
                              padding: EdgeInsets.zero,
                              onPressed: controller.selectAll,
                              icon: const Icon(Icons.select_all, size: 20),
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 22, child: VerticalDivider(width: 18)),
                    PopupMenuButton<String>(
                      tooltip: l10n.insertMenu,
                      onSelected: (value) {
                        switch (value) {
                          case 'text':
                            actions.onInsertText();
                          case 'image':
                            actions.onInsertImage();
                          case 'attachment':
                            actions.onInsertAttachment();
                          case 'stamps':
                            if (actions.onOpenStamps != null) {
                              actions.onOpenStamps!();
                            } else {
                              unawaited(showVectorStampTray(context, controller));
                            }
                          case 'ruler':
                            if (actions.onToggleRuler != null) {
                              actions.onToggleRuler!();
                            } else {
                              controller.brushState.toggleRuler();
                            }
                          case 'body':
                            actions.onInsertBody();
                          case 'bodyStyle':
                            unawaited(_openBodyStyle(context));
                        }
                      },
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: 'text',
                          enabled: !controller.readOnly,
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            leading: const Icon(Icons.title, size: 20),
                            title: Text(l10n.insertText),
                          ),
                        ),
                        PopupMenuItem(
                          value: 'image',
                          enabled: !controller.readOnly,
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            leading: const Icon(Icons.image_outlined, size: 20),
                            title: Text(l10n.insertImage),
                          ),
                        ),
                        PopupMenuItem(
                          value: 'attachment',
                          enabled: !controller.readOnly,
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            leading: const Icon(Icons.attach_file, size: 20),
                            title: Text(l10n.insertAttachment),
                          ),
                        ),
                        PopupMenuItem(
                          key: const ValueKey('insert-stamps'),
                          value: 'stamps',
                          enabled: !controller.readOnly,
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            leading: const Icon(
                              Icons.auto_awesome_outlined,
                              size: 20,
                            ),
                            title: Text(l10n.stampsTitle),
                          ),
                        ),
                        PopupMenuItem(
                          key: const ValueKey('insert-ruler'),
                          value: 'ruler',
                          enabled: !controller.readOnly,
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            leading: Icon(
                              Icons.straighten_rounded,
                              size: 20,
                              color: controller.brushState.rulerOpen
                                  ? scheme.primary
                                  : null,
                            ),
                            title: Text(
                              controller.brushState.rulerOpen
                                  ? l10n.rulerHide
                                  : l10n.toolRuler,
                            ),
                          ),
                        ),
                        PopupMenuItem(
                          value: 'body',
                          enabled:
                              !controller.readOnly &&
                              !infinite &&
                              !controller.isBookSourcePage,
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            leading: const Icon(Icons.notes, size: 20),
                            title: Text(l10n.insertBody),
                          ),
                        ),
                        PopupMenuItem(
                          value: 'bodyStyle',
                          key: const ValueKey('insert-body-style'),
                          enabled:
                              !controller.readOnly &&
                              !infinite &&
                              !controller.isBookSourcePage &&
                              controller.page?.body != null,
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            leading: const Icon(Icons.format_size, size: 20),
                            title: Text(l10n.bodyTextStyle),
                          ),
                        ),
                      ],
                      child: Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(8, 8, 12, 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.add, size: 20),
                            const SizedBox(width: 4),
                            Text(l10n.insertMenu, style: const TextStyle(fontSize: 12)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            );
    }

    Widget buildSculpturalDock() {
      // RepaintBoundary-isolated sculpted floating dock (NO per-frame resizing
      // BackdropFilter blur) so width morphing runs at locked 144Hz without GPU
      // texture re-allocation stutter. Concentric corner geometry: 22 = 18 + 4.
      final isLight = Theme.of(context).brightness == Brightness.light;
      return RepaintBoundary(
        child: Container(
          key: const ValueKey('editor-floating-dock'),
          decoration: BoxDecoration(
            color: MeowoSurface.floatingColor(scheme).withValues(
              alpha: isLight ? 0.96 : 0.95,
            ),
            borderRadius: BorderRadius.circular(22),
            border: MeowoSurface.hairlineBorder(context),
            boxShadow: MeowoSurface.elevatedShadows(context, floating: true),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            type: MaterialType.transparency,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 58),
              child: buildToolRow(),
            ),
          ),
        ),
      );
    }

    if (floatingOverlay && wideDock) {
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
          child: Center(child: buildSculpturalDock()),
        ),
      );
    }

    return Material(
      color: wideDock && !infinite ? scheme.surfaceContainerLow : scheme.surface,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!wideDock || infinite) const Divider(height: 1),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 38),
              child: Builder(
                builder: (context) {
                  final narrowPageBar = MediaQuery.sizeOf(context).width < 520;
                  return Row(
                    children: [
                      const SizedBox(width: 4),
                      if (infinite) ...[
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                compactIcon(
                                  tooltip: l10n.previousPage,
                                  icon: Icons.chevron_left,
                                  onPressed: controller.previousSummary != null
                                      ? () => controller.turnPage(-1)
                                      : null,
                                ),
                                Tooltip(
                                  message: l10n.pageOverview,
                                  child: TextButton(
                                    key: const ValueKey('page-count-button'),
                                    onPressed: actions.onOpenPagePicker,
                                    style: TextButton.styleFrom(
                                      minimumSize: Size.zero,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 4,
                                      ),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 168,
                                      ),
                                      child: Text(
                                        (controller.page?.title.isNotEmpty ??
                                                false)
                                            ? '${controller.page!.title} · ${controller.pageIndex + 1}/${controller.pages.length}'
                                            : l10n.infiniteSheetLabel(
                                                controller.pageIndex + 1,
                                                controller.pages.length,
                                              ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          fontFeatures: [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                compactIcon(
                                  tooltip: l10n.nextPage,
                                  icon: Icons.chevron_right,
                                  onPressed: controller.nextSummary != null
                                      ? () => controller.turnPage(1)
                                      : null,
                                ),
                                if (!controller.readOnly &&
                                    actions.onRenameCurrentSheet != null)
                                  compactIcon(
                                    key: const ValueKey(
                                      'infinite-rename-sheet-button',
                                    ),
                                    tooltip: l10n.renameSheet,
                                    icon: Icons.drive_file_rename_outline,
                                    onPressed: actions.onRenameCurrentSheet,
                                  ),
                                if (!controller.readOnly)
                                  compactIcon(
                                    key: const ValueKey(
                                      'infinite-add-sheet-button',
                                    ),
                                    tooltip: l10n.infiniteAddSheet,
                                    icon: Icons.note_add_outlined,
                                    onPressed: controller.addPageAfterCurrent,
                                  ),
                                compactIcon(
                                  tooltip: l10n.infiniteResetOrigin,
                                  icon: Icons.my_location_outlined,
                                  onPressed: actions.onResetInfiniteOrigin,
                                ),
                                compactIcon(
                                  tooltip: l10n.fitContent,
                                  icon: Icons.fit_screen_outlined,
                                  onPressed: actions.onFitInfiniteContent,
                                ),
                                if (controller.pageHasMindmapConnectors &&
                                    !controller.readOnly &&
                                    actions.onRelayoutMindmap != null)
                                  compactIcon(
                                    key: const ValueKey(
                                      'infinite-relayout-mindmap',
                                    ),
                                    tooltip: l10n.mindmapRelayoutTree,
                                    icon: Icons.account_tree_outlined,
                                    onPressed: actions.onRelayoutMindmap,
                                  ),
                                if (controller.pageHasMindmapConnectors &&
                                    actions.onStartMindmapPresentation != null)
                                  compactIcon(
                                    key: const ValueKey(
                                      'infinite-present-mindmap',
                                    ),
                                    tooltip: l10n.mindmapPresent,
                                    icon: Icons.slideshow_outlined,
                                    onPressed:
                                        actions.onStartMindmapPresentation,
                                  ),
                                if (actions.onToggleMinimap != null)
                                  compactIcon(
                                    key: const ValueKey(
                                      'infinite-toggle-minimap',
                                    ),
                                    tooltip: l10n.spatialMinimap,
                                    icon: actions.minimapVisible
                                        ? Icons.map
                                        : Icons.map_outlined,
                                    color: actions.minimapVisible
                                        ? scheme.primary
                                        : null,
                                    onPressed: actions.onToggleMinimap,
                                  ),
                                compactIcon(
                                  key: const ValueKey('page-background-button'),
                                  tooltip: l10n.pageBackground,
                                  icon: Icons.wallpaper_outlined,
                                  onPressed: controller.readOnly
                                      ? null
                                      : actions.onPickPageBackground,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ] else ...[
                        const SizedBox(width: 4),
                        compactIcon(
                          tooltip: l10n.previousPage,
                          icon: Icons.chevron_left,
                          onPressed: controller.previousSummary != null
                              ? () => controller.turnPage(-1)
                              : null,
                        ),
                        Flexible(
                          fit: FlexFit.loose,
                          child: Tooltip(
                            message: l10n.pageOverview,
                            child: TextButton(
                              key: const ValueKey('page-count-button'),
                              onPressed: actions.onOpenPagePicker,
                              style: TextButton.styleFrom(
                                minimumSize: Size.zero,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                l10n.pageIndicator(
                                  controller.pageLabelOrNumber(
                                    controller.pageIndex,
                                  ),
                                  controller.pages.length,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                softWrap: false,
                                style: const TextStyle(
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ),
                        ),
                        compactIcon(
                          tooltip: l10n.nextPage,
                          icon: Icons.chevron_right,
                          onPressed: controller.nextSummary != null
                              ? () => controller.turnPage(1)
                              : null,
                        ),
                        if (!narrowPageBar && controller.meta.isBook)
                          compactIcon(
                            tooltip: l10n.bookSourceHint,
                            icon: Icons.info_outline,
                            onPressed: () =>
                                showMessageDialog(context, l10n.bookSourceHint),
                          ),
                        const Spacer(),
                        buildPageMoreMenu(),
                        if (!narrowPageBar)
                          compactIcon(
                            tooltip: l10n.fitPage,
                            icon: Icons.fit_screen_outlined,
                            onPressed: actions.onFitPage,
                          ),
                      ],
                      _ZoomLabel(notifier: zoomNotifier),
                      const SizedBox(width: 4),
                    ],
                  );
                },
              ),
            ),
            if (!wideDock)
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 58),
                child: ShaderMask(
                  shaderCallback: (bounds) => const LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      Colors.white,
                      Colors.white,
                      Colors.transparent,
                    ],
                    stops: [0.0, 0.94, 1.0],
                  ).createShader(bounds),
                  blendMode: BlendMode.dstIn,
                  child: buildToolRow(),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Center(child: buildSculpturalDock()),
              ),
          ],
        ),
      ),
    );
  }
}

class _ToolInputBadge extends StatelessWidget {
  const _ToolInputBadge({required this.isStylus});

  final bool isStylus;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: Container(
        width: 14,
        height: 14,
        decoration: BoxDecoration(
          color: isStylus ? scheme.primary : scheme.secondaryContainer,
          shape: BoxShape.circle,
          border: Border.all(color: scheme.surface, width: 1.0),
        ),
        child: Icon(
          isStylus ? Icons.edit_rounded : Icons.touch_app_rounded,
          size: 9,
          color: isStylus ? scheme.onPrimary : scheme.onSecondaryContainer,
        ),
      ),
    );
  }
}

class _PhysicalToolButton extends StatefulWidget {
  const _PhysicalToolButton({
    super.key,
    required this.kind,
    required this.label,
    required this.selected,
    required this.enabled,
    required this.inkColor,
    required this.onTap,
    this.brushKind = BrushKind.ballpoint,
    this.fingerAssigned = false,
    this.stylusAssigned = false,
  });

  final PhysicalToolKind kind;
  final String label;
  final bool selected;
  final bool enabled;
  final Color inkColor;
  final BrushKind brushKind;
  final bool fingerAssigned;
  final bool stylusAssigned;
  final ValueChanged<PointerDeviceKind?> onTap;

  @override
  State<_PhysicalToolButton> createState() => _PhysicalToolButtonState();
}

class _PhysicalToolButtonState extends State<_PhysicalToolButton> {
  PointerDeviceKind? _lastPointerKind;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final secondaryAssigned =
        !widget.selected && (widget.fingerAssigned || widget.stylusAssigned);
    return Semantics(
      button: true,
      enabled: widget.enabled,
      selected: widget.selected,
      label: widget.label,
      child: Tooltip(
        message: widget.label,
        excludeFromSemantics: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (event) => _lastPointerKind = event.kind,
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(18),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: widget.enabled
                    ? () {
                        final kind = _lastPointerKind;
                        _lastPointerKind = null;
                        unawaited(HapticFeedback.selectionClick());
                        widget.onTap(kind);
                      }
                    : null,
                child: AnimatedContainer(
                  duration: MeowoMotion.reduce(context)
                      ? Duration.zero
                      : MeowoMotion.exitFast,
                  curve: MeowoMotion.standard,
                  width: 46,
                  height: 50,
                  decoration: BoxDecoration(
                    color: widget.selected
                        ? scheme.primaryContainer.withValues(alpha: 0.76)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(18),
                    border: secondaryAssigned
                        ? Border.all(
                            color: scheme.outlineVariant.withValues(alpha: 0.8),
                            width: 1.0,
                          )
                        : null,
                  ),
                  child: Stack(
                    alignment: Alignment.bottomCenter,
                    children: [
                      PhysicalToolNib(
                        kind: widget.kind,
                        selected: widget.selected,
                        enabled: widget.enabled,
                        inkColor: widget.inkColor,
                        brushKind: widget.brushKind,
                      ),
                      if (widget.stylusAssigned || widget.fingerAssigned)
                        Positioned(
                          top: 3,
                          right: 3,
                          child: _ToolInputBadge(
                            isStylus: widget.stylusAssigned,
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

class _ToolButton extends StatefulWidget {
  const _ToolButton({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.enabled = true,
    this.fingerAssigned = false,
    this.stylusAssigned = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final ValueChanged<PointerDeviceKind?> onTap;
  final bool enabled;
  final bool fingerAssigned;
  final bool stylusAssigned;

  @override
  State<_ToolButton> createState() => _ToolButtonState();
}

class _ToolButtonState extends State<_ToolButton> {
  PointerDeviceKind? _lastPointerKind;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fgColor = !widget.enabled
        ? scheme.onSurface.withValues(alpha: 0.32)
        : (widget.selected
              ? scheme.onPrimaryContainer
              : scheme.onSurfaceVariant);
    final secondaryAssigned =
        !widget.selected && (widget.fingerAssigned || widget.stylusAssigned);
    return Semantics(
      button: true,
      enabled: widget.enabled,
      selected: widget.selected,
      label: widget.label,
      child: Tooltip(
        message: widget.label,
        excludeFromSemantics: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (event) => _lastPointerKind = event.kind,
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(18),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: widget.enabled
                    ? () {
                        final kind = _lastPointerKind;
                        _lastPointerKind = null;
                        unawaited(HapticFeedback.selectionClick());
                        widget.onTap(kind);
                      }
                    : null,
                child: AnimatedContainer(
                  duration: MeowoMotion.reduce(context)
                      ? Duration.zero
                      : MeowoMotion.exitFast,
                  curve: MeowoMotion.standard,
                  width: 44,
                  height: 46,
                  decoration: BoxDecoration(
                    color: widget.selected
                        ? scheme.primaryContainer
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(18),
                    border: secondaryAssigned
                        ? Border.all(
                            color: scheme.outlineVariant.withValues(alpha: 0.8),
                            width: 1.0,
                          )
                        : null,
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Icon(widget.icon, size: 20, color: fgColor),
                      if (widget.stylusAssigned || widget.fingerAssigned)
                        Positioned(
                          top: 3,
                          right: 3,
                          child: _ToolInputBadge(
                            isStylus: widget.stylusAssigned,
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

List<Color> _quickBrushColors(EditorController controller) {
  final defaults = controller.tool == EditorTool.highlighter
      ? AppColors.highlighterPalette
      : AppColors.penPalette;
  final result = <Color>[];
  final seen = <int>{};
  for (final color in [...controller.recentColors, ...defaults]) {
    if (seen.add(color.toARGB32())) {
      result.add(color);
      if (result.length >= 4) break;
    }
  }
  return result;
}

class _QuickColorDot extends StatelessWidget {
  const _QuickColorDot({
    required this.color,
    required this.selected,
    required this.enabled,
    required this.label,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final bool enabled;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hex = color.toARGB32().toRadixString(16).padLeft(8, '0');
    return Semantics(
      button: true,
      enabled: enabled,
      selected: selected,
      label: label,
      onTap: enabled ? onTap : null,
      child: ExcludeSemantics(
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: MeowoPressScale(
            enabled: enabled,
            child: InkWell(
              key: ValueKey('quick-color-$hex'),
              borderRadius: BorderRadius.circular(18),
              onTap: enabled
                  ? () {
                      unawaited(HapticFeedback.selectionClick());
                      onTap();
                    }
                  : null,
              child: SizedBox(
                width: 32,
                height: 44,
                child: Center(
                  child: AnimatedContainer(
                    duration: MeowoMotion.reduce(context)
                        ? Duration.zero
                        : MeowoMotion.enterFast,
                    curve: MeowoMotion.standard,
                    width: selected ? 21 : 16,
                    height: selected ? 21 : 16,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: selected ? scheme.primary : scheme.outline,
                        width: selected ? 2.4 : 1.0,
                      ),
                      boxShadow: selected
                          ? [
                              BoxShadow(
                                color: color.withValues(alpha: 0.35),
                                blurRadius: 6,
                              ),
                            ]
                          : const [],
                    ),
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

IconData _brushKindIcon(BrushKind kind) {
  return switch (kind) {
    BrushKind.ballpoint => Icons.create_outlined,
    BrushKind.fountain => Icons.draw_outlined,
    BrushKind.brush => Icons.brush,
    BrushKind.marker => Icons.border_color_outlined,
    BrushKind.pencil => Icons.edit_outlined,
    BrushKind.dashed => Icons.more_horiz,
    BrushKind.tape => Icons.visibility_off_outlined,
  };
}

Future<void> showQuickBrushSheet(
  BuildContext context,
  EditorController controller,
) => _showQuickBrushSheet(context, controller);

Future<void> _showQuickBrushSheet(
  BuildContext context,
  EditorController controller,
) {
  final isHighlighter = controller.tool == EditorTool.highlighter;
  final palette = isHighlighter
      ? AppColors.highlighterPalette
      : AppColors.penPalette;
  final wide = MediaQuery.sizeOf(context).width >= 600;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    constraints: BoxConstraints(
      maxWidth: wide ? 460 : double.infinity,
      maxHeight: MediaQuery.sizeOf(context).height * 0.85,
    ),
    builder: (sheetContext) => ListenableBuilder(
      listenable: Listenable.merge([controller, controller.brushState]),
      builder: (context, _) {
        final l10n = context.l10n;
        final scheme = Theme.of(context).colorScheme;
        final width = controller.activeWidth;
        final smoothing = controller.brushState.inkSmoothing;
        return Padding(
          key: const ValueKey('brush-quick-sheet'),
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LiveInkPreviewRibbon(
                  key: const ValueKey('brush-live-preview'),
                  color: controller.activeColor,
                  strokeWidth: width,
                  highlighter: isHighlighter,
                  brushKind: controller.brushState.penBrush,
                ),
                const SizedBox(height: 14),
                if (!isHighlighter) ...[
                  Text(
                    l10n.brushKind,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final kind in BrushKind.values)
                        Builder(
                          builder: (context) {
                            final selected =
                                controller.brushState.penBrush == kind;
                            return ChoiceChip(
                              key: ValueKey('quick-brush-${kind.name}'),
                              showCheckmark: false,
                              avatar: Icon(
                                _brushKindIcon(kind),
                                size: 17,
                                color: selected
                                    ? scheme.onPrimaryContainer
                                    : scheme.onSurfaceVariant,
                              ),
                              label: Text(
                                switch (kind) {
                                  BrushKind.ballpoint => l10n.brushBallpoint,
                                  BrushKind.fountain => l10n.brushFountain,
                                  BrushKind.brush => l10n.brushCalligraphy,
                                  BrushKind.marker => l10n.brushMarker,
                                  BrushKind.pencil => l10n.brushPencil,
                                  BrushKind.dashed => l10n.brushDashed,
                                  BrushKind.tape => l10n.brushTape,
                                },
                                style: TextStyle(
                                  fontWeight: selected
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: selected
                                      ? scheme.onPrimaryContainer
                                      : scheme.onSurface,
                                ),
                              ),
                              selected: selected,
                              selectedColor: scheme.primaryContainer,
                              side: BorderSide(
                                color: selected
                                    ? scheme.primary
                                    : scheme.outlineVariant.withValues(
                                        alpha: 0.85,
                                      ),
                                width: selected ? 1.4 : 1.0,
                              ),
                              onSelected: (_) {
                                unawaited(HapticFeedback.selectionClick());
                                controller.brushState.setPenBrush(kind);
                              },
                            );
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                ],
                Text(
                  l10n.penColor,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final color in palette)
                      InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => controller.setActiveColor(color),
                        child: AnimatedContainer(
                          duration: MeowoMotion.reduce(context)
                              ? Duration.zero
                              : MeowoMotion.exitFast,
                          curve: MeowoMotion.standard,
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: color.toARGB32() ==
                                      controller.activeColor.toARGB32()
                                  ? scheme.primary
                                  : scheme.outline,
                              width: color.toARGB32() ==
                                      controller.activeColor.toARGB32()
                                  ? 2.6
                                  : 1.2,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Text(
                      l10n.strokeWidth,
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const Spacer(),
                    Text(
                      '${width.toStringAsFixed(1)} pt',
                      style: const TextStyle(
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                MeowoExpressiveSlider(
                  value: width.clamp(0.5, isHighlighter ? 40.0 : 20.0),
                  min: isHighlighter ? 6.0 : 0.5,
                  max: isHighlighter ? 40.0 : 20.0,
                  semanticLabel: l10n.strokeWidth,
                  semanticFormatterCallback: (v) => '${v.toStringAsFixed(1)} pt',
                  onChanged: controller.setActiveWidth,
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Text(
                      l10n.inkSmoothing,
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const Spacer(),
                    Text(
                      '${(smoothing * 100).round()}%',
                      style: const TextStyle(
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                MeowoExpressiveSlider(
                  key: const ValueKey('ink-smoothing-slider'),
                  value: smoothing,
                  min: 0.0,
                  max: 1.0,
                  semanticLabel: l10n.inkSmoothing,
                  onChanged: controller.brushState.setInkSmoothing,
                ),
                const Divider(height: 16),
                SwitchListTile.adaptive(
                  key: const ValueKey('scribble-to-erase-switch'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    l10n.scribbleToErase,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  subtitle: Text(
                    l10n.scribbleToEraseSubtitle,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  value: controller.brushState.scribbleToErase,
                  onChanged: controller.setScribbleToErase,
                ),
                SwitchListTile.adaptive(
                  key: const ValueKey('smart-highlighter-switch'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    l10n.smartStraightHighlighter,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  subtitle: Text(
                    l10n.smartStraightHighlighterSubtitle,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  value: controller.brushState.smartStraightHighlighter,
                  onChanged: controller.setSmartStraightHighlighter,
                ),
                SwitchListTile.adaptive(
                  key: const ValueKey('multi-finger-gestures-switch'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    l10n.multiFingerGestures,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  subtitle: Text(
                    l10n.multiFingerGesturesSubtitle,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  value: controller.brushState.multiFingerGestures,
                  onChanged: controller.setMultiFingerGestures,
                ),
                SwitchListTile.adaptive(
                  key: const ValueKey('quick-shape-switch'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    l10n.quickShapeGesture,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  subtitle: Text(
                    l10n.quickShapeGestureSubtitle,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  value: controller.brushState.quickShape,
                  onChanged: controller.setQuickShape,
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

IconData _shapeKindIcon(ShapeKind kind) {
  return switch (kind) {
    ShapeKind.line => Icons.show_chart,
    ShapeKind.arrow => Icons.arrow_forward,
    ShapeKind.doubleArrow => Icons.sync_alt_rounded,
    ShapeKind.rectangle => Icons.crop_square,
    ShapeKind.roundedRect => Icons.rounded_corner_rounded,
    ShapeKind.ellipse => Icons.circle_outlined,
    ShapeKind.diamond => Icons.diamond_outlined,
    ShapeKind.triangle => Icons.change_history_rounded,
  };
}

class _EditorGlassPill extends StatelessWidget {
  const _EditorGlassPill({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: MeowoSurface.floatingGlassDecoration(
        context,
        radius: 18,
        lightAlpha: 0.96,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          child: child,
        ),
      ),
    );
  }
}

/// Floating frosted corner status pills (`< Page >` on leading corner,
/// `[more] [fit] [zoom%]` on trailing corner) that sit in the empty studio-desk
/// margins at the top of wide tablet canvases, costing ZERO vertical page height
/// and leaving the entire bottom width free for the sculptural physical-nib dock.
class EditorFloatingCornerPills extends StatelessWidget {
  const EditorFloatingCornerPills({
    super.key,
    required this.controller,
    required this.actions,
    required this.zoomNotifier,
  });

  final EditorController controller;
  final EditorScreenActions actions;
  final ValueNotifier<double> zoomNotifier;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final infinite = controller.kind == DocumentKind.infinite;

    Widget compactIcon({
      Key? key,
      required String tooltip,
      required IconData icon,
      Color? color,
      required VoidCallback? onPressed,
    }) {
      return IconButton(
        key: key,
        tooltip: tooltip,
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
        onPressed: onPressed,
        icon: Icon(icon, size: 19, color: color),
      );
    }

    final leadingPill = _EditorGlassPill(
      child: infinite
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                compactIcon(
                  tooltip: l10n.previousPage,
                  icon: Icons.chevron_left,
                  onPressed: controller.previousSummary != null
                      ? () => controller.turnPage(-1)
                      : null,
                ),
                Tooltip(
                  message: l10n.pageOverview,
                  child: TextButton(
                    key: const ValueKey('page-count-button'),
                    onPressed: actions.onOpenPagePicker,
                    style: TextButton.styleFrom(
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: MeowoDirectionalTicker(
                      valueKey:
                          '${controller.pageIndex}-${controller.pages.length}-${controller.page?.title ?? ''}',
                      numericOrder: controller.pageIndex,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 168),
                        child: Text(
                          (controller.page?.title.isNotEmpty ?? false)
                              ? '${controller.page!.title} · ${controller.pageIndex + 1}/${controller.pages.length}'
                              : l10n.infiniteSheetLabel(
                                  controller.pageIndex + 1,
                                  controller.pages.length,
                                ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                compactIcon(
                  tooltip: l10n.nextPage,
                  icon: Icons.chevron_right,
                  onPressed: controller.nextSummary != null
                      ? () => controller.turnPage(1)
                      : null,
                ),
                if (!controller.readOnly &&
                    actions.onRenameCurrentSheet != null)
                  compactIcon(
                    key: const ValueKey('infinite-rename-sheet-button'),
                    tooltip: l10n.renameSheet,
                    icon: Icons.drive_file_rename_outline,
                    onPressed: actions.onRenameCurrentSheet,
                  ),
                if (!controller.readOnly)
                  compactIcon(
                    key: const ValueKey('infinite-add-sheet-button'),
                    tooltip: l10n.infiniteAddSheet,
                    icon: Icons.note_add_outlined,
                    onPressed: controller.addPageAfterCurrent,
                  ),
                SizedBox(
                  height: 16,
                  child: VerticalDivider(
                    width: 8,
                    thickness: 0.8,
                    color: MeowoSurface.dividerColor(scheme),
                  ),
                ),
                compactIcon(
                  tooltip: l10n.infiniteResetOrigin,
                  icon: Icons.my_location_outlined,
                  onPressed: actions.onResetInfiniteOrigin,
                ),
                compactIcon(
                  tooltip: l10n.fitContent,
                  icon: Icons.fit_screen_outlined,
                  onPressed: actions.onFitInfiniteContent,
                ),
                if (controller.pageHasMindmapConnectors &&
                    !controller.readOnly &&
                    actions.onRelayoutMindmap != null)
                  compactIcon(
                    key: const ValueKey('infinite-relayout-mindmap'),
                    tooltip: l10n.mindmapRelayoutTree,
                    icon: Icons.account_tree_outlined,
                    onPressed: actions.onRelayoutMindmap,
                  ),
                if (controller.pageHasMindmapConnectors &&
                    actions.onStartMindmapPresentation != null)
                  compactIcon(
                    key: const ValueKey('infinite-present-mindmap'),
                    tooltip: l10n.mindmapPresent,
                    icon: Icons.slideshow_outlined,
                    onPressed: actions.onStartMindmapPresentation,
                  ),
                if (actions.onToggleMinimap != null)
                  compactIcon(
                    key: const ValueKey('infinite-toggle-minimap'),
                    tooltip: l10n.spatialMinimap,
                    icon: actions.minimapVisible
                        ? Icons.map
                        : Icons.map_outlined,
                    color: actions.minimapVisible ? scheme.primary : null,
                    onPressed: actions.onToggleMinimap,
                  ),
                compactIcon(
                  key: const ValueKey('page-background-button'),
                  tooltip: l10n.pageBackground,
                  icon: Icons.wallpaper_outlined,
                  onPressed: controller.readOnly
                      ? null
                      : actions.onPickPageBackground,
                ),
              ],
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                compactIcon(
                  tooltip: l10n.previousPage,
                  icon: Icons.chevron_left,
                  onPressed: controller.previousSummary != null
                      ? () => controller.turnPage(-1)
                      : null,
                ),
                Tooltip(
                  message: l10n.pageOverview,
                  child: TextButton(
                    key: const ValueKey('page-count-button'),
                    onPressed: actions.onOpenPagePicker,
                    style: TextButton.styleFrom(
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: MeowoDirectionalTicker(
                      valueKey:
                          '${controller.pageIndex}-${controller.pages.length}',
                      numericOrder: controller.pageIndex,
                      child: Text(
                        l10n.pageIndicator(
                          controller.pageLabelOrNumber(controller.pageIndex),
                          controller.pages.length,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        softWrap: false,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ),
                compactIcon(
                  tooltip: l10n.nextPage,
                  icon: Icons.chevron_right,
                  onPressed: controller.nextSummary != null
                      ? () => controller.turnPage(1)
                      : null,
                ),
                compactIcon(
                  key: const ValueKey('editor-doc-details-button'),
                  tooltip: l10n.documentDetails,
                  icon: Icons.info_outline,
                  onPressed: () =>
                      showDocumentDetailsDialog(context, controller),
                ),
              ],
            ),
    );

    final trailingPill = _EditorGlassPill(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!infinite) ...[
            MeowoAnchoredMenuButton<String>(
              tooltip: l10n.more,
              icon: const Icon(Icons.more_horiz, size: MeowoIconSize.sm),
              iconSize: MeowoIconSize.sm,
              iconConstraints: const BoxConstraints(
                minWidth: 34,
                minHeight: 34,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 176, maxWidth: 240),
              onSelected: (value) {
                switch (value) {
                  case 'add':
                    actions.onAddPage();
                  case 'duplicate':
                    actions.onDuplicatePage();
                  case 'background':
                    actions.onPickPageBackground();
                  case 'delete':
                    actions.onDeletePage();
                  case 'fit':
                    actions.onFitPage();
                }
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: 'add',
                  enabled: !controller.readOnly,
                  child: Text(l10n.addPage),
                ),
                PopupMenuItem(
                  value: 'duplicate',
                  enabled: !controller.readOnly && !controller.isBookSourcePage,
                  child: Text(l10n.duplicatePage),
                ),
                PopupMenuItem(
                  value: 'background',
                  key: const ValueKey('page-more-background'),
                  enabled: !controller.readOnly && !controller.isBookSourcePage,
                  child: Text(l10n.pageBackground),
                ),
                PopupMenuItem(
                  value: 'delete',
                  enabled:
                      !controller.readOnly &&
                      controller.pages.length > 1 &&
                      !controller.isBookSourcePage,
                  child: Text(l10n.deletePage),
                ),
                const PopupMenuDivider(),
                PopupMenuItem(value: 'fit', child: Text(l10n.fitPage)),
              ],
            ),
            compactIcon(
              tooltip: l10n.fitPage,
              icon: Icons.fit_screen_outlined,
              onPressed: actions.onFitPage,
            ),
          ],
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(2, 0, 8, 0),
            child: _ZoomLabel(notifier: zoomNotifier),
          ),
        ],
      ),
    );

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: leadingPill,
          ),
        ),
        const SizedBox(width: 8),
        trailingPill,
      ],
    );
  }
}

Future<void> showDocumentDetailsDialog(
  BuildContext context,
  EditorController controller,
) {
  final l10n = context.l10n;
  final scheme = Theme.of(context).colorScheme;
  final meta = controller.meta;
  final book = meta.book;
  final isBook = meta.isBook;
  final format = book?.format.toUpperCase() ?? '';
  final kindLabel = switch (meta.kind) {
    DocumentKind.book =>
      format.isNotEmpty ? '${l10n.kindBook} · $format' : l10n.kindBook,
    DocumentKind.infinite => l10n.kindInfinite,
    DocumentKind.paged => l10n.kindPaged,
  };
  final author = book?.author.trim() ?? '';
  final totalPages = controller.pages.length;
  final totalAnnotations = controller.pages.fold<int>(
    0,
    (sum, page) => sum + page.annotationCount,
  );
  String formatTimestamp(int ms) {
    if (ms <= 0) return '—';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }

  Widget detailRow(String label, String value, {bool tabular = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 84,
            child: Text(
              label,
              style: MeowoType.captionStyle(scheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              style: MeowoType.labelStyle(
                scheme.onSurface,
                weight: FontWeight.w500,
                tabularFigures: tabular,
              ),
            ),
          ),
        ],
      ),
    );
  }

  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Row(
        children: [
          Icon(
            isBook
                ? Icons.menu_book_outlined
                : (meta.isInfinite
                      ? Icons.open_with
                      : Icons.description_outlined),
            size: MeowoIconSize.md,
            color: scheme.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              l10n.documentDetails,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              detailRow(l10n.titleLabel, meta.title),
              detailRow(l10n.documentType, kindLabel),
              if (author.isNotEmpty) detailRow(l10n.documentAuthor, author),
              detailRow(
                l10n.pageOverview,
                l10n.pageIndicator(
                  controller.pageLabelOrNumber(controller.pageIndex),
                  totalPages,
                ),
                tabular: true,
              ),
              detailRow(
                l10n.documentAnnotations,
                '$totalAnnotations',
                tabular: true,
              ),
              if (!isBook && !meta.isInfinite)
                detailRow(
                  l10n.paperPreset,
                  meta.paper.preset.toUpperCase(),
                ),
              detailRow(
                l10n.sortCreated,
                formatTimestamp(meta.createdAt),
                tabular: true,
              ),
              detailRow(
                l10n.sortUpdated,
                formatTimestamp(meta.updatedAt),
                tabular: true,
              ),
              if (isBook) ...[
                const SizedBox(height: 10),
                Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
                const SizedBox(height: 10),
                Text(
                  l10n.bookSourceHint,
                  style: MeowoType.captionStyle(
                    scheme.onSurfaceVariant,
                    weight: FontWeight.w400,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(l10n.close),
        ),
      ],
    ),
  );
}

class _ZoomLabel extends StatelessWidget {
  const _ZoomLabel({required this.notifier});
  final ValueNotifier<double> notifier;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: notifier,
      builder: (context, zoom, _) => ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 40, maxWidth: 80),
        child: Text(
          '${(zoom * 100).round()}%',
          key: const ValueKey('zoom-percentage'),
          textAlign: TextAlign.center,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: MeowoType.captionStyle(
            Theme.of(context).colorScheme.onSurfaceVariant,
            weight: FontWeight.w600,
            tabularFigures: true,
          ),
        ),
      ),
    );
  }
}

String _localizedBuiltInStampName(AppLocalizations l10n, String key) =>
    switch (key) {
      'star' => l10n.stampStar,
      'important' => l10n.stampImportant,
      'question' => l10n.stampQuestion,
      'check' => l10n.stampCheck,
      'callout' => l10n.stampCallout,
      'bracket' => l10n.stampBracket,
      'axes' => l10n.stampAxes,
      'venn' => l10n.stampVenn,
      'diamond' => l10n.stampDiamond,
      'rightTriangle' => l10n.stampRightTriangle,
      _ => key,
    };

/// Opens Meowo's reusable Vector Stamps & Academic Diagrams tray.
Future<void> showVectorStampTray(
  BuildContext context,
  EditorController controller, {
  Offset? insertCenter,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => _VectorStampTraySheet(
      controller: controller,
      insertCenter: insertCenter,
    ),
  );
}

class _VectorStampTraySheet extends StatefulWidget {
  const _VectorStampTraySheet({
    required this.controller,
    this.insertCenter,
  });
  final EditorController controller;
  final Offset? insertCenter;

  @override
  State<_VectorStampTraySheet> createState() => _VectorStampTraySheetState();
}

class _VectorStampTraySheetState extends State<_VectorStampTraySheet> {
  int _tab = 0;

  Future<void> _confirmDeleteStamp(VectorStamp stamp) async {
    final l10n = context.l10n;
    final confirmed = await showMeowoDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.stampDelete),
        content: Text(stamp.name),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      widget.controller.deleteCustomStamp(stamp.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final controller = widget.controller;

    return SafeArea(
      top: false,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final stamps = _tab == 0 ? builtInVectorStamps : controller.customStamps;
          final canWrite = !controller.readOnly;
          return ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 440),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_outlined,
                        size: 20,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l10n.stampsTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SegmentedButton<int>(
                    showSelectedIcon: false,
                    style: SegmentedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    segments: [
                      ButtonSegment(
                        value: 0,
                        label: Text(
                          l10n.stampsBuiltIn,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      ButtonSegment(
                        value: 1,
                        label: Text(
                          l10n.stampsCustom,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                    selected: {_tab},
                    onSelectionChanged: (sel) {
                      if (sel.isNotEmpty) setState(() => _tab = sel.first);
                    },
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: stamps.isEmpty
                        ? SingleChildScrollView(
                            padding: const EdgeInsets.symmetric(
                              vertical: 24,
                              horizontal: 12,
                            ),
                            child: Text(
                              l10n.stampsEmptyCustom,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            ),
                          )
                        : GridView.builder(
                            shrinkWrap: true,
                            gridDelegate:
                                const SliverGridDelegateWithMaxCrossAxisExtent(
                                  maxCrossAxisExtent: 112,
                                  mainAxisSpacing: 10,
                                  crossAxisSpacing: 10,
                                  childAspectRatio: 0.90,
                                ),
                            itemCount: stamps.length,
                            itemBuilder: (context, index) {
                              final stamp = stamps[index];
                              final label = stamp.builtIn
                                  ? _localizedBuiltInStampName(l10n, stamp.name)
                                  : stamp.name;
                              return InkWell(
                                key: ValueKey('stamp-tile-${stamp.id}'),
                                borderRadius: BorderRadius.circular(14),
                                onTap: canWrite
                                    ? () {
                                        unawaited(
                                          HapticFeedback.selectionClick(),
                                        );
                                        controller.insertStamp(
                                          stamp,
                                          center: widget.insertCenter,
                                        );
                                        Navigator.of(context).pop();
                                      }
                                    : null,
                                onLongPress: !stamp.builtIn && canWrite
                                    ? () => unawaited(_confirmDeleteStamp(stamp))
                                    : null,
                                child: Stack(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: scheme.surfaceContainerHigh,
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color: MeowoSurface.dividerColor(
                                            scheme,
                                          ),
                                          width: 0.8,
                                        ),
                                      ),
                                      child: Column(
                                        children: [
                                          Expanded(
                                            child: CustomPaint(
                                              painter: StampPreviewPainter(
                                                stamp: stamp,
                                                color: controller.penColor,
                                                darkSurface: isDark,
                                              ),
                                              child: const SizedBox.expand(),
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            label,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall,
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (!stamp.builtIn && canWrite)
                                      Positioned(
                                        top: 0,
                                        right: 0,
                                        child: IconButton(
                                          key: ValueKey(
                                            'stamp-delete-${stamp.id}',
                                          ),
                                          tooltip: l10n.stampDelete,
                                          padding: EdgeInsets.zero,
                                          constraints: const BoxConstraints(
                                            minWidth: 32,
                                            minHeight: 32,
                                          ),
                                          iconSize: 16,
                                          icon: Icon(
                                            Icons.close_rounded,
                                            color: scheme.onSurfaceVariant,
                                          ),
                                          onPressed: () => unawaited(
                                            _confirmDeleteStamp(stamp),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

Future<void> _promptSaveSelectionAsStamp(
  BuildContext context,
  EditorController controller,
) async {
  final l10n = context.l10n;
  if (controller.customStamps.length >= maxCustomStamps) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(l10n.stampLimitReached)));
    return;
  }
  final name = await showMeowoDialog<String>(
    context: context,
    builder: (_) => const _SaveStampNameDialog(),
  );
  if (name == null || name.trim().isEmpty || !context.mounted) return;
  final ok = controller.saveSelectionAsStamp(name.trim());
  if (!ok || !context.mounted) return;
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(l10n.stampSavedNotice)));
}

class _SaveStampNameDialog extends StatefulWidget {
  const _SaveStampNameDialog();

  @override
  State<_SaveStampNameDialog> createState() => _SaveStampNameDialogState();
}

class _SaveStampNameDialogState extends State<_SaveStampNameDialog> {
  final TextEditingController _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.stampSaveSelection),
      content: TextField(
        key: const ValueKey('save-stamp-name-input'),
        controller: _name,
        autofocus: true,
        maxLength: 32,
        textInputAction: TextInputAction.done,
        onSubmitted: (v) {
          if (v.trim().isNotEmpty) Navigator.of(context).pop(v.trim());
        },
        decoration: InputDecoration(hintText: l10n.stampNameHint),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('save-stamp-confirm'),
          onPressed: () {
            final v = _name.text.trim();
            if (v.isNotEmpty) Navigator.of(context).pop(v);
          },
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
