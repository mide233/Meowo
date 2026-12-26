import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/anchored_menu.dart';
import '../../ui/controls.dart';
import '../../ui/home_chrome.dart';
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

part 'editor_selection_bars.dart';
part 'editor_bottom_bar.dart';
part 'editor_floating_pills.dart';

/// Dispatches shared [EditorScreenActions] menu item values from editor and
/// reader top bar overflow menus.
void handleEditorMenuAction(String value, EditorScreenActions actions) {
  switch (value) {
    case 'rename':
      actions.onRename();
    case 'meowo':
      actions.onExportMeowo();
    case 'markdown':
      actions.onExportMarkdown();
    case 'copyPageLink':
      actions.onCopyPageLink?.call();
    case 'clipRegion':
      actions.onClipRegionToStudyBoard?.call();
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
  }
}

/// Shared top bar height used by both Note/Annotate [EditorTopBar] and Book
/// [ReaderTopChrome] so switching tabs or modes never shifts the top chrome.
const double kMeowoWorkspaceTopBarHeight = MeowoControl.topBarHeight;

Widget _buildCompactEditorIcon({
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

void _handlePageMoreMenuAction(String value, EditorScreenActions actions) {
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
}

List<PopupMenuEntry<String>> _buildPageMoreMenuItems(
  BuildContext context,
  EditorController controller,
) {
  final l10n = context.l10n;
  return [
    PopupMenuItem(
      value: 'add',
      enabled: !controller.readOnly,
      child: MeowoMenuRow(
        icon: Icons.note_add_outlined,
        label: l10n.addPage,
      ),
    ),
    PopupMenuItem(
      value: 'duplicate',
      enabled: !controller.readOnly && !controller.isBookSourcePage,
      child: MeowoMenuRow(
        icon: Icons.content_copy_outlined,
        label: l10n.duplicatePage,
      ),
    ),
    PopupMenuItem(
      value: 'background',
      key: const ValueKey('page-more-background'),
      enabled: !controller.readOnly && !controller.isBookSourcePage,
      child: MeowoMenuRow(
        icon: Icons.wallpaper_outlined,
        label: l10n.pageBackground,
      ),
    ),
    PopupMenuItem(
      value: 'delete',
      enabled:
          !controller.readOnly &&
          controller.pages.length > 1 &&
          !controller.isBookSourcePage,
      child: MeowoMenuRow(
        icon: Icons.delete_outline,
        label: l10n.deletePage,
        destructive: true,
      ),
    ),
    const PopupMenuDivider(),
    PopupMenuItem(
      value: 'fit',
      child: MeowoMenuRow(
        icon: Icons.fit_screen_outlined,
        label: l10n.fitPage,
      ),
    ),
  ];
}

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
    this.onToggleAudioNotes,
    required this.onOpenAttachments,
    required this.onPickColor,
    required this.onPickWidth,
    required this.onPickPressureCurve,
    required this.onInsertText,
    required this.onInsertImage,
    required this.onInsertAttachment,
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
  final VoidCallback? onToggleAudioNotes;
  final VoidCallback onOpenAttachments;
  final VoidCallback onPickColor;
  final VoidCallback onPickWidth;
  final VoidCallback onPickPressureCurve;
  final VoidCallback onInsertText;
  final VoidCallback onInsertImage;
  final VoidCallback onInsertAttachment;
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
    this.hideTitle = false,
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
  final bool hideTitle;
  final bool focusMode;
  final VoidCallback? onToggleFocus;
  final bool navPanelOpen;
  final bool layersPanelOpen;
  final VoidCallback? onToggleNavPanel;
  final bool animateTrailing;

  Future<void> _exportSelected(BuildContext context, String value) async {
    if (value == 'focus') {
      onToggleFocus?.call();
      return;
    }
    handleEditorMenuAction(value, actions);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final compact = MediaQuery.sizeOf(context).width < 620;
    return Material(
      color: scheme.surface,
      child: SafeArea(
        bottom: false,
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
              else if (hideTitle)
                Expanded(
                  child: Row(
                    children: [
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
                )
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
                      label: controller.meta.isBook
                          ? l10n.readerSearch
                          : l10n.searchInNote,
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
                    if (controller.meta.isBook) ...[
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
                    ],
                    if (!controller.readOnly && hideTitle)
                      PopupMenuItem(
                        height: 40,
                        key: const ValueKey('editor-rename-doc'),
                        value: 'rename',
                        child: _EditorMenuRow(
                          icon: Icons.drive_file_rename_outline,
                          label: l10n.renameDocument,
                        ),
                      ),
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
    return MeowoScaleSwitcher(
      scaleBegin: 0.90,
      sizeDuration: MeowoMotion.exitFast,
      child: content,
    );
  }
}
