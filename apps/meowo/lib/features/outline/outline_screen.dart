import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../data/export_models.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../platform/export_target.dart';
import '../../ui/anchored_menu.dart';
import '../../ui/confirm_dialog.dart';
import '../../ui/error_feedback.dart';
import '../../ui/home_chrome.dart';
import '../../ui/input_dialog.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import '../editor/document_nav_sheet.dart';
import '../editor/editor_bars.dart';
import '../editor/editor_controller.dart';
import '../editor/wiki_link_helper.dart';
import 'outline_block_model.dart';
import 'outline_block_widgets.dart';
import 'outline_controller.dart';
import 'outline_header.dart';
import 'outline_inline_editor.dart';
import 'outline_menus.dart';

class OutlineScreen extends StatefulWidget {
  const OutlineScreen({
    super.key,
    required this.editorController,
    required this.controller,
    required this.workspace,
    this.leadingTabsSlot,
    this.viewportWrapper,
    this.initialPageId,
  });

  final EditorController editorController;
  final OutlineController controller;
  final WorkspaceController workspace;
  final Widget? leadingTabsSlot;
  final Widget Function(Widget child)? viewportWrapper;
  final String? initialPageId;

  @override
  State<OutlineScreen> createState() => OutlineScreenState();
}

class OutlineScreenState extends State<OutlineScreen> {
  static const String _navTabSettingKey = 'editor.navPanelTab';

  final ScrollController _scrollCtrl = ScrollController();
  final Map<String, GlobalKey> _blockKeys = <String, GlobalKey>{};
  String? _lastRevealedBlockId;
  int _lastPrunedBufferVersion = -1;
  int _overlaySelectedIndex = 0;
  String? _lastOverlayKey;
  final TextEditingController _findCtrl = TextEditingController();
  final TextEditingController _replaceCtrl = TextEditingController();
  final FocusNode _findFocus = FocusNode();
  final FocusNode _replaceFocus = FocusNode();
  final FocusNode _titleFocus = FocusNode();
  OutlineTextEditingController? _activeTextCtrl;
  bool _navPanelOpen = false;
  bool _navPanelUserToggled = false;
  bool _showReplace = false;
  double _lastLayoutWidth = 0;
  String? _lastScrolledPageId;
  late DocumentNavTab _navPanelTab = _loadRememberedNavTab();
  bool _ioBusy = false;

  OutlineController get ctrl => widget.controller;

  DocumentNavTab _loadRememberedNavTab() {
    try {
      final raw = ctrl.repository.getSetting(_navTabSettingKey)?.trim();
      if (raw != null && raw.isNotEmpty) {
        for (final v in DocumentNavTab.values) {
          if (v.name == raw) return v;
        }
      }
    } catch (_) {}
    return DocumentNavTab.pages;
  }

  void _rememberNavTab(DocumentNavTab tab) {
    if (_navPanelTab != tab && mounted) {
      setState(() => _navPanelTab = tab);
    } else {
      _navPanelTab = tab;
    }
    if (!ctrl.readOnly) {
      try {
        ctrl.repository.setSetting(_navTabSettingKey, tab.name);
      } catch (_) {}
    }
  }

  bool _canDockNavPanel(double width) => width >= 760;

  bool _effectiveNavPanelOpen({double? availableWidth}) {
    if (_navPanelUserToggled) return _navPanelOpen;
    final width = availableWidth ?? _lastLayoutWidth;
    return width >= 1040 && !ctrl.readMode;
  }

  @override
  void initState() {
    super.initState();
    ctrl.addListener(_onChanged);
    _findFocus.addListener(_onFindFocusChanged);
    _replaceFocus.addListener(_onFindFocusChanged);
    _titleFocus.addListener(_onFindFocusChanged);
    _lastScrolledPageId = ctrl.activePage?.id;
    if (widget.initialPageId != null && widget.initialPageId!.isNotEmpty) {
      unawaited(ctrl.initialize(initialPageId: widget.initialPageId!));
    }
  }

  @override
  void didUpdateWidget(covariant OutlineScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onChanged);
      widget.controller.addListener(_onChanged);
      _blockKeys.clear();
      _lastRevealedBlockId = null;
      _activeTextCtrl = null;
      _lastScrolledPageId = widget.controller.activePage?.id;
      _findCtrl.text = widget.controller.findQuery;
      _replaceCtrl.clear();
      _showReplace = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scrollCtrl.hasClients) {
          _scrollCtrl.jumpTo(0);
        }
      });
    }
    if (widget.initialPageId != null &&
        widget.initialPageId != oldWidget.initialPageId &&
        widget.initialPageId!.isNotEmpty) {
      unawaited(ctrl.selectPage(widget.initialPageId!));
    }
  }

  @override
  void dispose() {
    ctrl.removeListener(_onChanged);
    _findFocus.removeListener(_onFindFocusChanged);
    _replaceFocus.removeListener(_onFindFocusChanged);
    _titleFocus.removeListener(_onFindFocusChanged);
    _scrollCtrl.dispose();
    _findCtrl.dispose();
    _replaceCtrl.dispose();
    _findFocus.dispose();
    _replaceFocus.dispose();
    _titleFocus.dispose();
    super.dispose();
  }

  void _onFindFocusChanged() {
    if (mounted) setState(() {});
  }

  void _onChanged() {
    if (!mounted) return;
    final nextPageId = ctrl.activePage?.id;
    if (nextPageId != _lastScrolledPageId) {
      _lastScrolledPageId = nextPageId;
      _blockKeys.clear();
      _lastRevealedBlockId = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scrollCtrl.hasClients) {
          _scrollCtrl.jumpTo(0);
        }
      });
    }
    final focusedId = ctrl.focusedBlockId;
    if (focusedId != _lastRevealedBlockId) {
      _lastRevealedBlockId = focusedId;
      if (focusedId != null) _revealBlock(focusedId);
    }
    if (!ctrl.findOpen && _findCtrl.text.isNotEmpty) {
      _findCtrl.clear();
    }
    final overlayKey = ctrl.slashTrigger != null
        ? 's:${ctrl.slashTrigger!.query}'
        : (ctrl.wikiTrigger != null ? 'w:${ctrl.wikiTrigger!.query}' : null);
    if (overlayKey != _lastOverlayKey) {
      _lastOverlayKey = overlayKey;
      _overlaySelectedIndex = 0;
    }
    if (ctrl.bufferVersion != _lastPrunedBufferVersion) {
      _lastPrunedBufferVersion = ctrl.bufferVersion;
      final liveIds = {for (final b in ctrl.blocks) b.id};
      _blockKeys.removeWhere((id, _) => !liveIds.contains(id));
    }
    setState(() {});
  }

  void _revealBlock(String blockId) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _blockKeys[blockId]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: MeowoMotion.reduce(context)
              ? Duration.zero
              : MeowoMotion.enterFast,
          alignment: 0.25,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
        return;
      }
      final idx = ctrl.blocks.indexWhere((b) => b.id == blockId);
      if (idx < 0 || !_scrollCtrl.hasClients || ctrl.blocks.isEmpty) return;
      final max = _scrollCtrl.position.maxScrollExtent;
      final target = (max * (idx + 0.5) / ctrl.blocks.length).clamp(0.0, max);
      _scrollCtrl.jumpTo(target);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final retryCtx = _blockKeys[blockId]?.currentContext;
        if (retryCtx != null) {
          Scrollable.ensureVisible(
            retryCtx,
            duration: MeowoMotion.reduce(context)
                ? Duration.zero
                : MeowoMotion.enterFast,
            alignment: 0.25,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          );
        }
      });
    });
  }

  void _revealActiveFindMatch() {
    if (ctrl.findMatches.isEmpty) return;
    final safeIdx = ctrl.findActiveIndex.clamp(0, ctrl.findMatches.length - 1);
    final m = ctrl.findMatches[safeIdx];
    if (m.blockIndex < 0 || m.blockIndex >= ctrl.blocks.length) return;
    final b = ctrl.blocks[m.blockIndex];
    if (b.kind == OutlineBlockKind.toggle &&
        b.collapsed &&
        m.field == OutlineFindField.secondaryText) {
      ctrl.toggleCollapseBlock(m.blockIndex);
    }
    _revealBlock(b.id);
  }

  void _focusFindMatch(bool forward) {
    final m = forward ? ctrl.nextFindMatch() : ctrl.prevFindMatch();
    if (m == null || m.blockIndex < 0 || m.blockIndex >= ctrl.blocks.length) {
      return;
    }
    final b = ctrl.blocks[m.blockIndex];
    if (b.kind == OutlineBlockKind.toggle &&
        b.collapsed &&
        m.field == OutlineFindField.secondaryText) {
      ctrl.toggleCollapseBlock(m.blockIndex);
    }
    _revealBlock(b.id);
  }

  void _jumpToBlock(String blockId) {
    _revealBlock(blockId);
    if (!ctrl.readMode && !ctrl.readOnly) {
      ctrl.focusBlock(blockId, offset: 0);
    }
  }

  Future<void> _selectPageWithFeedback(
    String pageId, {
    bool warnIfTrashedOrMissing = false,
  }) async {
    if (warnIfTrashedOrMissing) {
      final match = ctrl.allPages.where((p) => p.id == pageId).firstOrNull;
      if (match == null) {
        if (mounted) {
          showErrorSnackBar(context, context.l10n.outlinePageLoadFailed);
        }
        return;
      }
      if (match.isTrashed && mounted) {
        showPlainSnackBar(context, context.l10n.outlineSectionTrash(1));
      }
    }
    final ok = await ctrl.selectPage(pageId);
    if (!ok && mounted) {
      showErrorSnackBar(
        context,
        ctrl.saveError ?? ctrl.loadError ?? context.l10n.outlinePageLoadFailed,
      );
    }
  }

  void _navigateOverlay(int delta) {
    final slash = ctrl.slashTrigger;
    final wiki = ctrl.wikiTrigger;
    final int count;
    if (slash != null) {
      count = filterSlashItems(slash.query).length;
    } else if (wiki != null) {
      final q = wiki.query.trim().toLowerCase();
      final matches = ctrl.activePages
          .where((p) =>
              p.title.trim().isNotEmpty &&
              (q.isEmpty || p.title.toLowerCase().contains(q)))
          .take(8)
          .length;
      count = matches + (wiki.query.trim().isNotEmpty ? 1 : 0);
    } else {
      return;
    }
    if (count <= 0) return;
    setState(() {
      _overlaySelectedIndex = (_overlaySelectedIndex + delta) % count;
      if (_overlaySelectedIndex < 0) _overlaySelectedIndex += count;
    });
  }

  bool _selectHighlightedOverlay() {
    final slash = ctrl.slashTrigger;
    if (slash != null) {
      final items = filterSlashItems(slash.query);
      if (items.isEmpty) return false;
      final idx = _overlaySelectedIndex.clamp(0, items.length - 1);
      unawaited(_handleSlashSelect(items[idx]));
      return true;
    }
    final wiki = ctrl.wikiTrigger;
    if (wiki != null) {
      final q = wiki.query.trim().toLowerCase();
      final matches = ctrl.activePages
          .where((p) =>
              p.title.trim().isNotEmpty &&
              (q.isEmpty || p.title.toLowerCase().contains(q)))
          .take(8)
          .toList();
      final cleanQ = wiki.query.trim();
      final total = matches.length + (cleanQ.isNotEmpty ? 1 : 0);
      if (total <= 0) return false;
      final idx = _overlaySelectedIndex.clamp(0, total - 1);
      if (idx < matches.length) {
        ctrl.applyWikiSuggestion(matches[idx].title);
      } else {
        unawaited(_createAndApplyWikiSuggestion(cleanQ));
      }
      return true;
    }
    return false;
  }

  Future<void> _createAndApplyWikiSuggestion(String title) async {
    final parentId = ctrl.activePage?.id;
    if (parentId == null) return;
    final created = await ctrl.createPage(
      parentId: parentId,
      title: title,
      openAfter: false,
    );
    if (!mounted || ctrl.isDisposed || created == null) return;
    ctrl.applyWikiSuggestion(created.title);
  }

  bool handleBack() {
    if (ctrl.slashTrigger != null || ctrl.wikiTrigger != null) {
      ctrl.dismissOverlays();
      return true;
    }
    if (ctrl.findOpen) {
      ctrl.setFindOpen(false);
      return true;
    }
    if (_canDockNavPanel(_lastLayoutWidth) && _effectiveNavPanelOpen()) {
      setState(() {
        _navPanelUserToggled = true;
        _navPanelOpen = false;
      });
      return true;
    }
    return false;
  }

  Future<void> _back() async {
    try {
      await widget.workspace.showLibrary();
    } catch (e) {
      if (mounted) {
        showErrorSnackBar(context, describeError(context.l10n, e));
      }
    }
  }

  Future<void> _toggleNavPanel() async {
    if (_canDockNavPanel(_lastLayoutWidth)) {
      final currentlyOpen = _effectiveNavPanelOpen();
      setState(() {
        _navPanelUserToggled = true;
        _navPanelOpen = !currentlyOpen;
      });
      return;
    }
    await showDocumentNavigationSideSheet(
      context,
      controller: widget.editorController,
      initialTab: _navPanelTab,
      onTabChanged: _rememberNavTab,
      onSelectOutlinePage: (id) => unawaited(_selectPageWithFeedback(id)),
      onJumpOutlineBlock: (idx) {
        if (idx >= 0 && idx < ctrl.blocks.length) {
          _jumpToBlock(ctrl.blocks[idx].id);
        }
      },
      onOpenOutlineBacklink: (docId, outlinePageId) {
        if (docId == ctrl.documentId && outlinePageId != null) {
          unawaited(_selectPageWithFeedback(outlinePageId));
        } else if (outlinePageId != null) {
          unawaited(widget.workspace.openOutlinePage(docId, outlinePageId));
        } else {
          unawaited(widget.workspace.openDocument(docId));
        }
      },
      onOpenMemo: (memoId) {
        unawaited(widget.workspace.openSourceRef(SourceRef(memoId: memoId)));
      },
    );
  }

  bool get _zh => Localizations.localeOf(context).languageCode == 'zh';

  bool get _isFindInputFocused =>
      _findFocus.hasFocus || _replaceFocus.hasFocus || _titleFocus.hasFocus;

  void _applyFormatMarker(String marker) {
    if (ctrl.readOnly || ctrl.readMode) return;
    final tc = _activeTextCtrl;
    if (tc == null || ctrl.focusedBlockId == null) return;
    final idx = ctrl.blocks.indexWhere((b) => b.id == ctrl.focusedBlockId);
    if (idx < 0) return;
    final next = toggleInlineMarker(tc.logicalValue, marker);
    tc.setLogicalValue(next);
    ctrl.updateBlockText(
      idx,
      next.text,
      cursorOffset: next.selection.baseOffset,
      applyInputRules: false,
    );
  }

  Future<void> _insertLinkDialog() async {
    if (ctrl.readOnly || ctrl.readMode) return;
    final targetBlockId = ctrl.focusedBlockId;
    if (targetBlockId == null) return;
    final l10n = context.l10n;
    final capturedValue = _activeTextCtrl?.logicalValue;
    final url = await showTextInputDialog(
      context,
      title: l10n.outlineInsertLink,
      hintText: 'https://...',
      confirmLabel: l10n.outlineInsert,
    );
    if (url == null || url.trim().isEmpty || !mounted || ctrl.isDisposed) {
      return;
    }
    var normalizedUrl = url.trim();
    if (!normalizedUrl.contains('://') &&
        !normalizedUrl.toLowerCase().startsWith('mailto:')) {
      normalizedUrl = 'https://$normalizedUrl';
    }
    final idx = ctrl.blocks.indexWhere((b) => b.id == targetBlockId);
    if (idx < 0 || !ctrl.blocks[idx].isTextual) return;
    final baseValue = capturedValue ??
        TextEditingValue(
          text: ctrl.blocks[idx].text,
          selection: TextSelection.collapsed(
            offset: ctrl.blocks[idx].text.length,
          ),
        );
    final next = applyInlineLink(baseValue, normalizedUrl);
    ctrl.applyTextReplacement(idx, next.text, next.selection.baseOffset);
  }

  Future<void> _renameNotebook() async {
    if (ctrl.readOnly) return;
    final l10n = context.l10n;
    final next = await showTextInputDialog(
      context,
      title: l10n.renameDocument,
      initialValue: ctrl.meta.title,
      confirmLabel: l10n.rename,
    );
    if (next == null || next.trim().isEmpty || !mounted) return;
    try {
      await widget.workspace.renameDocument(ctrl.documentId, next.trim());
    } catch (e) {
      if (mounted) {
        showErrorSnackBar(context, describeError(l10n, e));
      }
    }
  }

  Future<void> _handleSlashSelect(OutlineSlashItem item) async {
    final l10n = context.l10n;
    final trig = ctrl.slashTrigger;
    final afterIdx = trig?.blockIndex ?? ctrl.blocks.length - 1;
    if (item.isSpecialAction) {
      ctrl.consumeSlashTrigger();
      switch (item.specialId) {
        case 'image':
          await _pickAndInsertImage(afterIndex: afterIdx);
        case 'attachment':
          await _pickAndInsertAttachment(afterIndex: afterIdx);
        case 'subpage':
          final title = await showTextInputDialog(
            context,
            title: l10n.outlineNewSubPageTitle,
            hintText: l10n.outlinePageTitleHint,
            confirmLabel: l10n.create,
          );
          if (title != null &&
              title.trim().isNotEmpty &&
              mounted &&
              !ctrl.isDisposed) {
            await ctrl.insertSubPageEmbed(afterIdx, title.trim());
          }
      }
      return;
    }
    ctrl.applySlashCommand(item.kind, calloutVariant: item.calloutVariant);
  }

  Future<void> _pickAndInsertImage({int? afterIndex}) async {
    final l10n = context.l10n;
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'Images',
            extensions: ['png', 'jpg', 'jpeg', 'webp', 'gif'],
          ),
        ],
      );
      if (file == null || !mounted) return;
      final ext = file.name.split('.').last.toLowerCase();
      final mime = switch (ext) {
        'jpg' || 'jpeg' => 'image/jpeg',
        'webp' => 'image/webp',
        'gif' => 'image/gif',
        _ => 'image/png',
      };
      await ctrl.insertImageFromFile(
        file.path,
        name: file.name,
        mime: mime,
        afterIndex: afterIndex,
      );
    } catch (e) {
      if (mounted) showErrorSnackBar(context, describeError(l10n, e));
    }
  }

  Future<void> _pickAndInsertAttachment({int? afterIndex}) async {
    final l10n = context.l10n;
    try {
      final file = await openFile();
      if (file == null || !mounted) return;
      await ctrl.insertAttachmentFromFile(
        file.path,
        name: file.name,
        mime: file.mimeType ?? 'application/octet-stream',
        afterIndex: afterIndex,
      );
    } catch (e) {
      if (mounted) showErrorSnackBar(context, describeError(l10n, e));
    }
  }

  Future<void> _pickCoverImage() async {
    final l10n = context.l10n;
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'Images',
            extensions: ['png', 'jpg', 'jpeg', 'webp'],
          ),
        ],
      );
      if (file == null || !mounted) return;
      final ext = file.name.split('.').last.toLowerCase();
      final mime = switch (ext) {
        'jpg' || 'jpeg' => 'image/jpeg',
        'webp' => 'image/webp',
        _ => 'image/png',
      };
      await ctrl.setCoverFromFile(file.path, mime);
    } catch (e) {
      if (mounted) showErrorSnackBar(context, describeError(l10n, e));
    }
  }

  Future<void> _openAttachment(String url, String name, String mime) async {
    if (!url.startsWith('meowo-blob://')) return;
    final l10n = context.l10n;
    final sha = url.substring('meowo-blob://'.length);
    try {
      final path = await ctrl.resolveBlobFilePath(
        sha,
        mime: mime,
        fileName: name,
      );
      if (path == null || !mounted) return;
      await openFileWithSystem(path: path, mime: mime);
    } catch (e) {
      if (mounted) showErrorSnackBar(context, describeError(l10n, e));
    }
  }

  Future<void> _handleWikiLinkTap(String target) async {
    final norm = target.trim().toLowerCase();
    for (final p in ctrl.activePages) {
      if (p.title.trim().toLowerCase() == norm) {
        await ctrl.selectPage(p.id);
        return;
      }
    }
    if (!mounted) return;
    await openOrCreateWikiLink(context, widget.workspace, target);
  }

  Future<void> _handleLinkTap(String href) async {
    if (!href.startsWith('http://') && !href.startsWith('https://')) return;
    try {
      await openExternalUrl(href);
    } catch (error) {
      if (mounted) {
        showErrorSnackBar(context, describeError(context.l10n, error));
      }
    }
  }

  Future<bool> _confirmOutlineOverwrite(
    ExportDestination dest,
    AppLocalizations l10n,
  ) async {
    if (!dest.exists) return true;
    return showConfirmDialog(
      context,
      title: l10n.exportOverwriteTitle,
      content: SelectableText(l10n.exportOverwriteBody(dest.filePath)),
      confirmLabel: l10n.replace,
      destructive: false,
    );
  }

  Future<void> _exportMeowo() async {
    if (_ioBusy) return;
    _ioBusy = true;
    try {
      final l10n = context.l10n;
      final safeName = sanitizeFileTitle(ctrl.meta.title, fallback: l10n.untitled);
      final dest = await chooseExportDestination(
        suggestedName: '$safeName.meowo',
        mime: 'application/octet-stream',
      );
      if (dest == null || !mounted) return;
      var committed = false;
      try {
        if (!await _confirmOutlineOverwrite(dest, l10n) || !mounted) return;
        final flushed = await ctrl.flush();
        if (!flushed) {
          if (mounted) {
            showErrorSnackBar(
              context,
              ctrl.saveError ?? l10n.outlineSaveFailedExportCancelled,
            );
          }
          return;
        }
        await ctrl.repository.exportDocument(
          ctrl.documentId,
          dest.filePath,
          overwrite: dest.exists,
        );
        await commitExportDestination(dest);
        committed = true;
        if (mounted) {
          showPlainSnackBar(context, l10n.exportMeowoSuccess(dest.displayName));
        }
      } catch (e) {
        if (mounted) showErrorSnackBar(context, describeError(l10n, e));
      } finally {
        if (!committed) await discardExportDestination(dest);
      }
    } finally {
      _ioBusy = false;
    }
  }

  Future<void> _exportMarkdown() async {
    if (_ioBusy) return;
    _ioBusy = true;
    try {
      final l10n = context.l10n;
      final safeName = sanitizeFileTitle(ctrl.meta.title, fallback: l10n.untitled);
      final dest = await chooseExportDestination(
        suggestedName: '$safeName.md',
        mime: 'text/markdown',
      );
      if (dest == null || !mounted) return;
      var committed = false;
      try {
        if (!await _confirmOutlineOverwrite(dest, l10n) || !mounted) return;
        final flushed = await ctrl.flush();
        if (!flushed) {
          if (mounted) {
            showErrorSnackBar(
              context,
              ctrl.saveError ?? l10n.outlineSaveFailedExportCancelled,
            );
          }
          return;
        }
        await ctrl.repository.exportMarkdown(
          ctrl.documentId,
          dest.filePath,
          overwrite: dest.exists,
        );
        await commitExportDestination(dest);
        committed = true;
        if (mounted) {
          showPlainSnackBar(context, l10n.outlineExportedMarkdown);
        }
      } catch (e) {
        if (mounted) showErrorSnackBar(context, describeError(l10n, e));
      } finally {
        if (!committed) await discardExportDestination(dest);
      }
    } finally {
      _ioBusy = false;
    }
  }

  Future<void> _exportTree() async {
    if (_ioBusy) return;
    _ioBusy = true;
    try {
      final l10n = context.l10n;
      final dir = await getDirectoryPath();
      if (dir == null || !mounted) return;
      try {
        final flushed = await ctrl.flush();
        if (!flushed) {
          if (mounted) {
            showErrorSnackBar(
              context,
              ctrl.saveError ?? l10n.outlineSaveFailedExportCancelled,
            );
          }
          return;
        }
        var hasExistingContent = false;
        try {
          for (final entity in Directory(dir).listSync(followLinks: false)) {
            final name = entity.uri.pathSegments
                .where((s) => s.isNotEmpty)
                .lastOrNull ?? '';
            if (name == 'assets' || name.toLowerCase().endsWith('.md')) {
              hasExistingContent = true;
              break;
            }
          }
        } catch (_) {}
        if (hasExistingContent) {
          if (!mounted) return;
          final confirmed = await showConfirmDialog(
            context,
            title: l10n.exportOverwriteTitle,
            content: SelectableText(l10n.exportOverwriteBody(dir)),
            confirmLabel: l10n.replace,
            destructive: false,
          );
          if (!confirmed || !mounted) return;
        }
        final res = await ctrl.repository.exportOutlineMarkdownTreeAsync(
          ctrl.documentId,
          dir,
          overwrite: hasExistingContent,
        );
        if (mounted) {
          showPlainSnackBar(
            context,
            l10n.outlineExportedTreeSummary(res.exportedPages, res.exportedBlobs),
          );
        }
      } catch (e) {
        if (mounted) showErrorSnackBar(context, describeError(l10n, e));
      }
    } finally {
      _ioBusy = false;
    }
  }

  Future<void> _importTree() async {
    if (_ioBusy) return;
    _ioBusy = true;
    try {
      final l10n = context.l10n;
      final dir = await getDirectoryPath();
      if (dir == null || !mounted) return;
      try {
        final flushed = await ctrl.flush();
        if (!flushed) {
          if (mounted) {
            showErrorSnackBar(
              context,
              ctrl.saveError ?? l10n.outlineSaveFailedImportCancelled,
            );
          }
          return;
        }
        final res = await ctrl.repository.importOutlineMarkdownTreeAsync(
          dir,
          documentId: ctrl.documentId,
        );
        await ctrl.initialize();
        if (mounted) {
          showPlainSnackBar(
            context,
            l10n.outlineImportedTreeSummary(res.importedPages),
          );
        }
      } catch (e) {
        if (mounted) showErrorSnackBar(context, describeError(l10n, e));
      }
    } finally {
      _ioBusy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final canMutate = !ctrl.readOnly && !ctrl.readMode;

    bool isOutlineBlockFocused() {
      if (_isFindInputFocused) return false;
      return ctrl.focusedBlockId != null;
    }

    return LayoutBuilder(
        builder: (context, constraints) {
          _lastLayoutWidth = constraints.maxWidth;
          final availableWidth = constraints.maxWidth;
          final screenWidth = MediaQuery.sizeOf(context).width;
          final canDock = _canDockNavPanel(availableWidth);
          final navOpen =
              canDock && _effectiveNavPanelOpen(availableWidth: availableWidth);
          final panelWidth = availableWidth >= 1040 ? 312.0 : 288.0;
          final isRtl = Directionality.of(context) == TextDirection.rtl;
          final startInset = isRtl
              ? MediaQuery.paddingOf(context).right
              : MediaQuery.paddingOf(context).left;
          final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
          final wide = availableWidth >= 880;
          final focusedIdx = ctrl.focusedBlockId == null
              ? -1
              : ctrl.blocks.indexWhere((b) => b.id == ctrl.focusedBlockId);
          final focusedBlock =
              focusedIdx >= 0 ? ctrl.blocks[focusedIdx] : null;
          final canFormat = focusedBlock != null && focusedBlock.isTextual;
          final canIndent =
              focusedBlock != null && focusedBlock.isList && focusedBlock.indent < 5;
          final canOutdent =
              focusedBlock != null && focusedBlock.isList && focusedBlock.indent > 0;

          final dockedNavPanel = canDock
              ? MeowoReveal(
                  visible: navOpen,
                  axis: Axis.horizontal,
                  slideOffset: const Offset(-0.12, 0),
                  alignment: AlignmentDirectional.centerEnd,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: panelWidth + startInset,
                        child: DocumentNavPanel(
                          controller: widget.editorController,
                          tab: _navPanelTab,
                          docked: true,
                          active: navOpen,
                          onTabChanged: _rememberNavTab,
                          onSelectOutlinePage: (id) =>
                              unawaited(_selectPageWithFeedback(id)),
                          onJumpOutlineBlock: (idx) {
                            if (idx >= 0 && idx < ctrl.blocks.length) {
                              _jumpToBlock(ctrl.blocks[idx].id);
                            }
                          },
                          onOpenOutlineBacklink: (docId, outlinePageId) {
                            if (docId == ctrl.documentId &&
                                outlinePageId != null) {
                              unawaited(_selectPageWithFeedback(outlinePageId));
                            } else if (outlinePageId != null) {
                              unawaited(
                                widget.workspace.openOutlinePage(
                                  docId,
                                  outlinePageId,
                                ),
                              );
                            } else {
                              unawaited(widget.workspace.openDocument(docId));
                            }
                          },
                          onOpenMemo: (memoId) => unawaited(
                            widget.workspace.openSourceRef(
                              SourceRef(memoId: memoId),
                            ),
                          ),
                          onClose: () => setState(() {
                            _navPanelUserToggled = true;
                            _navPanelOpen = false;
                          }),
                        ),
                      ),
                      const VerticalDivider(width: 1),
                    ],
                  ),
                )
              : const SizedBox.shrink();

          final readOnlyBanner = Material(
            color: scheme.tertiaryContainer,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.lock_outline,
                    size: 15,
                    color: scheme.onTertiaryContainer,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      l10n.readOnlyBanner,
                      textAlign: TextAlign.center,
                      style: MeowoType.captionStyle(scheme.onTertiaryContainer),
                    ),
                  ),
                ],
              ),
            ),
          );

          final showInlineBreadcrumbStrip =
              widget.leadingTabsSlot != null && ctrl.breadcrumbs.length > 1;
          final editorColumn = CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.keyS, control: true):
                  () => unawaited(ctrl.flush()),
              const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () =>
                  unawaited(ctrl.flush()),
              const SingleActivator(
                LogicalKeyboardKey.escape,
                includeRepeats: false,
              ): () {
                if (_titleFocus.hasFocus) {
                  _titleFocus.unfocus();
                  return;
                }
                handleBack();
              },
              const SingleActivator(LogicalKeyboardKey.keyF, control: true):
                  () {
                ctrl.setFindOpen(true);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _findFocus.requestFocus();
                });
              },
              const SingleActivator(LogicalKeyboardKey.keyF, meta: true): () {
                ctrl.setFindOpen(true);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _findFocus.requestFocus();
                });
              },
              if (isOutlineBlockFocused()) ...{
                const SingleActivator(LogicalKeyboardKey.keyB, control: true):
                    () {
                  if (canMutate) _applyFormatMarker('**');
                },
                const SingleActivator(LogicalKeyboardKey.keyB, meta: true): () {
                  if (canMutate) _applyFormatMarker('**');
                },
                const SingleActivator(LogicalKeyboardKey.keyI, control: true):
                    () {
                  if (canMutate) _applyFormatMarker('*');
                },
                const SingleActivator(LogicalKeyboardKey.keyI, meta: true): () {
                  if (canMutate) _applyFormatMarker('*');
                },
                const SingleActivator(LogicalKeyboardKey.keyE, control: true):
                    () {
                  if (canMutate) _applyFormatMarker('`');
                },
                const SingleActivator(LogicalKeyboardKey.keyE, meta: true): () {
                  if (canMutate) _applyFormatMarker('`');
                },
                const SingleActivator(LogicalKeyboardKey.keyK, control: true):
                    () {
                  if (canMutate) unawaited(_insertLinkDialog());
                },
                const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () {
                  if (canMutate) unawaited(_insertLinkDialog());
                },
                const SingleActivator(
                  LogicalKeyboardKey.keyS,
                  control: true,
                  shift: true,
                ): () {
                  if (canMutate) _applyFormatMarker('~~');
                },
                const SingleActivator(
                  LogicalKeyboardKey.keyS,
                  meta: true,
                  shift: true,
                ): () {
                  if (canMutate) _applyFormatMarker('~~');
                },
                const SingleActivator(
                  LogicalKeyboardKey.keyH,
                  control: true,
                  shift: true,
                ): () {
                  if (canMutate) _applyFormatMarker('==');
                },
                const SingleActivator(
                  LogicalKeyboardKey.keyH,
                  meta: true,
                  shift: true,
                ): () {
                  if (canMutate) _applyFormatMarker('==');
                },
                const SingleActivator(LogicalKeyboardKey.keyZ, control: true):
                    () {
                  if (canMutate) ctrl.undo();
                },
                const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): () {
                  if (canMutate) ctrl.undo();
                },
                const SingleActivator(
                  LogicalKeyboardKey.keyZ,
                  control: true,
                  shift: true,
                ): () {
                  if (canMutate) ctrl.redo();
                },
                const SingleActivator(
                  LogicalKeyboardKey.keyZ,
                  meta: true,
                  shift: true,
                ): () {
                  if (canMutate) ctrl.redo();
                },
                const SingleActivator(LogicalKeyboardKey.keyY, control: true):
                    () {
                  if (canMutate) ctrl.redo();
                },
              },
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showInlineBreadcrumbStrip)
                  _buildBreadcrumbStrip(context, scheme, l10n),
                Expanded(child: _buildEditorBody(context, l10n)),
              ],
            ),
          );

          final mainWorkspace = Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              dockedNavPanel,
              Expanded(child: editorColumn),
            ],
          );

          return Material(
            color: MeowoSurface.pageColor(scheme),
            child: SafeArea(
              top: false,
              bottom: false,
              child: Column(
                children: [
                  _buildTopBar(
                    context,
                    availableWidth: availableWidth,
                    wide: wide,
                    navOpen: navOpen,
                  ),
                  MeowoReveal(
                    visible: ctrl.readOnly,
                    slideOffset: const Offset(0, -0.15),
                    alignment: Alignment.topCenter,
                    child: readOnlyBanner,
                  ),
                  MeowoReveal(
                    visible: ctrl.findOpen,
                    slideOffset: const Offset(0, -0.15),
                    alignment: Alignment.topCenter,
                    enterDuration: MeowoMotion.enterFast,
                    exitDuration: MeowoMotion.exitFast,
                    child: ctrl.findOpen
                        ? _buildFindBar(context, l10n)
                        : const SizedBox.shrink(),
                  ),
                  Expanded(
                    child: widget.viewportWrapper != null
                        ? widget.viewportWrapper!(mainWorkspace)
                        : mainWorkspace,
                  ),
                  MeowoReveal(
                    visible: canMutate && (keyboardOpen || screenWidth < 880),
                    slideOffset: const Offset(0, 0.14),
                    alignment: Alignment.bottomCenter,
                    enterDuration: MeowoMotion.enterFast,
                    exitDuration: MeowoMotion.exitFast,
                    child: TextFieldTapRegion(
                      child: OutlineFormatToolbar(
                      canUndo: ctrl.canUndo,
                      canRedo: ctrl.canRedo,
                      canFormat: canFormat,
                      canIndent: canIndent,
                      canOutdent: canOutdent,
                      onUndo: ctrl.undo,
                      onRedo: ctrl.redo,
                      onInsertSlash: () {
                        if (ctrl.blocks.isEmpty) return;
                        final idx = ctrl.focusedBlockId == null
                            ? ctrl.blocks.length - 1
                            : ctrl.blocks.indexWhere(
                                (b) => b.id == ctrl.focusedBlockId,
                              );
                        final safe = idx < 0 ? ctrl.blocks.length - 1 : idx;
                        ctrl.insertSlashTrigger(safe);
                      },
                      onFormatMarker: _applyFormatMarker,
                      onInsertLink: () => unawaited(_insertLinkDialog()),
                      onIndent: () {
                        final idx = ctrl.blocks.indexWhere(
                          (b) => b.id == ctrl.focusedBlockId,
                        );
                        if (idx >= 0) ctrl.indentBlock(idx);
                      },
                      onOutdent: () {
                        final idx = ctrl.blocks.indexWhere(
                          (b) => b.id == ctrl.focusedBlockId,
                        );
                        if (idx >= 0) ctrl.outdentBlock(idx);
                      },
                      onPickBlockType: () async {
                        final targetBlockId = ctrl.focusedBlockId;
                        if (targetBlockId == null) return;
                        final picked =
                            await showMeowoAdaptiveSheet<OutlineSlashItem>(
                              context: context,
                              builder: (ctx, sc) => Column(
                                children: [
                                  MeowoSheetHeader(
                                    title: ctx.l10n.outlineBlockType,
                                    onClose: () => Navigator.of(ctx).pop(),
                                  ),
                                  Divider(
                                    height: 1,
                                    color: MeowoSurface.dividerColor(
                                      Theme.of(ctx).colorScheme,
                                    ),
                                  ),
                                  Expanded(
                                    child: ListView(
                                      controller: sc,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 6,
                                      ),
                                      children: [
                                        for (final item in kOutlineSlashItems)
                                          if (!item.isSpecialAction)
                                            ListTile(
                                              dense: true,
                                              leading: Icon(
                                                item.icon,
                                                size: MeowoIconSize.sm,
                                              ),
                                              title: Text(
                                                item.labelFor(ctx.l10n),
                                              ),
                                              onTap: () =>
                                                  Navigator.of(ctx).pop(item),
                                            ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                        if (!mounted || picked == null) {
                          return;
                        }
                        final idx = ctrl.blocks.indexWhere(
                          (b) => b.id == targetBlockId,
                        );
                        if (idx >= 0) {
                          ctrl.convertBlockKind(
                            idx,
                            picked.kind,
                            calloutVariant: picked.calloutVariant,
                          );
                        }
                      },
                    ),
                      ),
                  ),
                ],
              ),
            ),
          );
        },
      );
  }

  Widget _buildBreadcrumbStrip(
    BuildContext context,
    ColorScheme scheme,
    AppLocalizations l10n,
  ) {
    final crumbs = ctrl.breadcrumbs;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        color: MeowoSurface.pageColor(scheme),
        border: Border(
          bottom: BorderSide(color: MeowoSurface.dividerColor(scheme)),
        ),
      ),
      child: _buildCollapsedBreadcrumbs(crumbs, scheme, l10n),
    );
  }

  Widget _buildCollapsedBreadcrumbs(
    List<OutlinePageSummary> crumbs,
    ColorScheme scheme,
    AppLocalizations l10n,
  ) {
    if (crumbs.isEmpty) return const SizedBox.shrink();
    String labelOf(OutlinePageSummary p) =>
        '${p.icon.isEmpty ? '' : '${p.icon} '}${p.title.isEmpty ? l10n.untitled : p.title}';
    final display = crumbs.length <= 3
        ? crumbs
        : [crumbs.first, crumbs.last];
    final collapsed = crumbs.length > 3;

    return Row(
      children: [
        for (var i = 0; i < display.length; i++) ...[
          if (i > 0) ...[
            Icon(
              Icons.chevron_right_rounded,
              size: MeowoIconSize.xs,
              color: scheme.onSurfaceVariant,
            ),
            if (collapsed) ...[
              Text(
                '...',
                style: MeowoType.captionStyle(scheme.onSurfaceVariant),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: MeowoIconSize.xs,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ],
          Flexible(
            flex: i == display.length - 1 ? 2 : 1,
            child: InkWell(
              borderRadius: BorderRadius.circular(MeowoRadius.xs),
              onTap: () => unawaited(ctrl.selectPage(display[i].id)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                child: Text(
                  labelOf(display[i]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeowoType.labelStyle(
                    i == display.length - 1
                        ? scheme.onSurface
                        : scheme.onSurfaceVariant,
                    weight: i == display.length - 1
                        ? FontWeight.w600
                        : FontWeight.w400,
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildTopBar(
    BuildContext context, {
    required double availableWidth,
    required bool wide,
    required bool navOpen,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final compact = availableWidth < 620;
    final hasTabs = widget.leadingTabsSlot != null;

    return Material(
      color: scheme.surface,
      child: SafeArea(
        bottom: false,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: MeowoSurface.dividerColor(scheme)),
            ),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMeowoWorkspaceTopBarHeight,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  IconButton(
                    iconSize: MeowoIconSize.md,
                    tooltip: l10n.backToLibrary,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: MeowoControl.toolbarIconConstraints,
                    icon: const Icon(Icons.arrow_back, size: MeowoIconSize.md),
                    onPressed: () => unawaited(_back()),
                  ),
                  IconButton(
                    key: const ValueKey('editor-nav-toggle'),
                    iconSize: MeowoIconSize.md,
                    tooltip: l10n.pageOverview,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: MeowoControl.toolbarIconConstraints,
                    isSelected: navOpen,
                    icon: Icon(
                      navOpen ? Icons.view_sidebar : Icons.view_sidebar_outlined,
                      size: MeowoIconSize.md,
                      color: navOpen ? scheme.primary : null,
                    ),
                    onPressed: () => unawaited(_toggleNavPanel()),
                  ),
                  if (hasTabs)
                    Expanded(child: widget.leadingTabsSlot!)
                  else
                    Expanded(
                      child: Row(
                        children: [
                          Expanded(
                            child: _buildCollapsedBreadcrumbs(
                              ctrl.breadcrumbs,
                              scheme,
                              l10n,
                            ),
                          ),
                          if (ctrl.readOnly)
                            Padding(
                              padding: const EdgeInsets.only(left: 4),
                              child: Icon(
                                Icons.lock_outline,
                                size: MeowoIconSize.xs,
                                color: scheme.outline,
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (!hasTabs)
                    EditorSaveIndicator(
                      controller: widget.editorController,
                      compact: compact,
                    ),
                  IconButton(
                    iconSize: MeowoIconSize.md,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: MeowoControl.toolbarIconConstraints,
                    tooltip: ctrl.readMode
                        ? l10n.outlineEditMode
                        : l10n.outlineReadMode,
                    onPressed: () => ctrl.setReadMode(!ctrl.readMode),
                    icon: MeowoIconSwap(
                      child: Icon(
                        ctrl.readMode
                            ? Icons.edit_outlined
                            : Icons.menu_book_outlined,
                        key: ValueKey('outline-mode-${ctrl.readMode}'),
                        size: MeowoIconSize.md,
                        color: ctrl.readMode ? scheme.primary : null,
                      ),
                    ),
                  ),
                  if (wide)
                    IconButton(
                      iconSize: MeowoIconSize.md,
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: MeowoControl.toolbarIconConstraints,
                      tooltip: ctrl.fullWidth
                          ? l10n.outlineReadableWidth
                          : l10n.outlineFullWidth,
                      icon: Icon(
                        ctrl.fullWidth
                            ? Icons.unfold_less_rounded
                            : Icons.unfold_more_rounded,
                        size: MeowoIconSize.md,
                      ),
                      onPressed: () => ctrl.setFullWidth(!ctrl.fullWidth),
                    ),
                  IconButton(
                    iconSize: MeowoIconSize.md,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: MeowoControl.toolbarIconConstraints,
                    tooltip: l10n.outlineFindInPage,
                    icon: const Icon(
                      Icons.search_rounded,
                      size: MeowoIconSize.md,
                    ),
                    onPressed: () {
                      final next = !ctrl.findOpen;
                      ctrl.setFindOpen(next);
                      if (next) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) _findFocus.requestFocus();
                        });
                      }
                    },
                  ),
                  MeowoAnchoredMenuButton<String>(
                    iconSize: MeowoIconSize.md,
                    tooltip: l10n.more,
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    iconConstraints: MeowoControl.toolbarIconConstraints,
                    icon: const Icon(Icons.more_vert, size: MeowoIconSize.md),
                    onSelected: (v) async {
                      final page = ctrl.activePage;
                      switch (v) {
                        case 'rename':
                          await _renameNotebook();
                        case 'pin':
                          if (page != null) await ctrl.togglePinPage(page.id);
                        case 'tpl':
                          final ok = await ctrl.saveActivePageAsTemplate();
                          if (!context.mounted) return;
                          if (ok) {
                            showPlainSnackBar(
                              context,
                              l10n.outlineSavedAsTemplate,
                            );
                          } else {
                            showErrorSnackBar(
                              context,
                              ctrl.saveError ?? l10n.outlineSaveFailedRetry,
                            );
                          }
                        case 'exp_meowo':
                          await _exportMeowo();
                        case 'exp_md':
                          await _exportMarkdown();
                        case 'exp_tree':
                          await _exportTree();
                        case 'imp_tree':
                          await _importTree();
                        case 'trash':
                          if (page != null && mounted) {
                            final ok = await showConfirmDialog(
                              context,
                              title: l10n.outlineMoveToTrashTitle,
                              content: Text(l10n.outlineMoveToTrashBody),
                              confirmLabel: l10n.moveToTrash,
                              destructive: true,
                            );
                            if (ok) await ctrl.trashPage(page.id);
                          }
                      }
                    },
                    itemBuilder: (_) => [
                      if (!ctrl.readOnly)
                        PopupMenuItem(
                          value: 'rename',
                          child: MeowoMenuRow(
                            icon: Icons.drive_file_rename_outline_rounded,
                            label: l10n.renameDocument,
                          ),
                        ),
                      if (!ctrl.readOnly && ctrl.activePage != null) ...[
                        PopupMenuItem(
                          value: 'pin',
                          child: MeowoMenuRow(
                            icon: ctrl.activePage!.pinned
                                ? Icons.push_pin_rounded
                                : Icons.push_pin_outlined,
                            label: ctrl.activePage!.pinned
                                ? l10n.outlineUnpinPage
                                : l10n.outlinePinPage,
                          ),
                        ),
                        PopupMenuItem(
                          value: 'tpl',
                          child: MeowoMenuRow(
                            icon: Icons.dashboard_customize_outlined,
                            label: l10n.outlineSaveAsTemplate,
                          ),
                        ),
                        const PopupMenuDivider(),
                      ],
                      PopupMenuItem(
                        value: 'exp_meowo',
                        child: MeowoMenuRow(
                          icon: Icons.archive_outlined,
                          label: l10n.exportMeowo,
                        ),
                      ),
                      PopupMenuItem(
                        value: 'exp_md',
                        child: MeowoMenuRow(
                          icon: Icons.description_outlined,
                          label: l10n.exportMarkdown,
                        ),
                      ),
                      PopupMenuItem(
                        value: 'exp_tree',
                        child: MeowoMenuRow(
                          icon: Icons.folder_copy_outlined,
                          label: l10n.outlineExportMarkdownFolder,
                        ),
                      ),
                      if (!ctrl.readOnly) ...[
                        PopupMenuItem(
                          value: 'imp_tree',
                          child: MeowoMenuRow(
                            icon: Icons.create_new_folder_outlined,
                            label: l10n.outlineImportMarkdownFolder,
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
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFindBar(BuildContext context, AppLocalizations l10n) {
    final scheme = Theme.of(context).colorScheme;
    final count = ctrl.findMatches.length;
    final idxLabel = count == 0 ? '0/0' : '${ctrl.findActiveIndex + 1}/$count';
    final canReplace = !ctrl.readOnly && !ctrl.readMode;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: MeowoSurface.chromeColor(scheme),
        border: Border(
          bottom: BorderSide(color: MeowoSurface.dividerColor(scheme)),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (canReplace)
                IconButton(
                  iconSize: MeowoIconSize.sm,
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: MeowoControl.toolbarIconConstraints,
                  tooltip: l10n.outlineToggleReplace,
                  icon: AnimatedRotation(
                    turns: _showReplace ? 0.25 : 0.0,
                    duration: MeowoMotion.reduce(context)
                        ? Duration.zero
                        : MeowoMotion.enterFast,
                    child: const Icon(Icons.chevron_right_rounded),
                  ),
                  onPressed: () => setState(() => _showReplace = !_showReplace),
                ),
              Expanded(
                child: TextField(
                  controller: _findCtrl,
                  focusNode: _findFocus,
                  style: MeowoType.labelStyle(scheme.onSurface),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: l10n.outlineFindHint,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    filled: true,
                    fillColor: MeowoSurface.blockColor(scheme),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(MeowoRadius.xs),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onChanged: (q) {
                    ctrl.setFindQuery(q);
                    _revealActiveFindMatch();
                  },
                  onSubmitted: (_) => _focusFindMatch(true),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                idxLabel,
                style: MeowoType.captionStyle(
                  scheme.onSurfaceVariant,
                  tabularFigures: true,
                ),
              ),
              IconButton(
                iconSize: MeowoIconSize.sm,
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: MeowoControl.toolbarIconConstraints,
                tooltip: l10n.outlineFindPrevious,
                icon: const Icon(Icons.keyboard_arrow_up_rounded),
                onPressed: ctrl.findMatches.isEmpty
                    ? null
                    : () => _focusFindMatch(false),
              ),
              IconButton(
                iconSize: MeowoIconSize.sm,
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: MeowoControl.toolbarIconConstraints,
                tooltip: l10n.outlineFindNext,
                icon: const Icon(Icons.keyboard_arrow_down_rounded),
                onPressed: ctrl.findMatches.isEmpty
                    ? null
                    : () => _focusFindMatch(true),
              ),
              IconButton(
                iconSize: MeowoIconSize.sm,
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: MeowoControl.toolbarIconConstraints,
                tooltip: l10n.close,
                icon: const Icon(Icons.close_rounded),
                onPressed: () => ctrl.setFindOpen(false),
              ),
            ],
          ),
          MeowoReveal(
            visible: canReplace && _showReplace,
            slideOffset: const Offset(0, -0.1),
            alignment: Alignment.topCenter,
            enterDuration: MeowoMotion.enterFast,
            exitDuration: MeowoMotion.exitFast,
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  const SizedBox(width: 36),
                  Expanded(
                    child: TextField(
                      controller: _replaceCtrl,
                      focusNode: _replaceFocus,
                      style: MeowoType.labelStyle(scheme.onSurface),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: l10n.outlineReplaceHint,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        filled: true,
                        fillColor: MeowoSurface.blockColor(scheme),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(MeowoRadius.xs),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => ctrl.replaceActiveMatch(_replaceCtrl.text),
                    child: Text(l10n.outlineReplace),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => ctrl.replaceAllMatches(_replaceCtrl.text),
                    child: Text(l10n.outlineReplaceAll),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEditorBody(BuildContext context, AppLocalizations l10n) {
    final scheme = Theme.of(context).colorScheme;
    if (ctrl.loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.5));
    }
    if (ctrl.loadError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline_rounded,
                size: 44,
                color: scheme.error,
              ),
              const SizedBox(height: 12),
              Text(
                l10n.errorGeneric,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                ctrl.loadError!,
                textAlign: TextAlign.center,
                style: MeowoType.captionStyle(scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => unawaited(ctrl.initialize()),
                child: Text(l10n.retry),
              ),
            ],
          ),
        ),
      );
    }
    final page = ctrl.activePage;
    if (page == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.account_tree_outlined,
                size: 44,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
              ),
              const SizedBox(height: 12),
              if (ctrl.readOnly)
                Text(
                  l10n.outlineEmptyReadOnly,
                  style: MeowoType.bodyStyle(scheme.onSurfaceVariant),
                )
              else
                FilledButton.icon(
                  icon: const Icon(Icons.add_rounded),
                  label: Text(l10n.outlineCreateFirstPage),
                  onPressed: () => unawaited(ctrl.createPage()),
                ),
            ],
          ),
        ),
      );
    }

    final blocks = ctrl.blocks;
    final orderedNumbers = ctrl.orderedListNumbers;
    final activeFindBlockIdx =
        ctrl.findOpen && ctrl.findMatches.isNotEmpty
            ? ctrl.findMatches[ctrl.findActiveIndex].blockIndex
            : -1;
    final maxW = ctrl.fullWidth ? double.infinity : 780.0;
    final isEmptyPage = ctrl.isEmptyPage;

    return LayoutBuilder(
      builder: (context, constraints) {
        final footerTapHeight = constraints.maxHeight.isFinite
            ? math.max(280.0, constraints.maxHeight * 0.55)
            : 280.0;
        return Stack(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: (ctrl.slashTrigger != null || ctrl.wikiTrigger != null)
              ? ctrl.dismissOverlays
              : null,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxW),
              child: ReorderableListView.builder(
                scrollController: _scrollCtrl,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                buildDefaultDragHandles: false,
                onReorderItem: (oldIndex, newIndex) => ctrl.moveBlock(
                  oldIndex,
                  newIndex > oldIndex ? newIndex + 1 : newIndex,
                ),
                header: OutlinePageHeader(
                  controller: ctrl,
                  titleFocusNode: _titleFocus,
                  onPickIcon: () async {
                    final icon = await showOutlineEmojiPicker(context);
                    if (icon != null) await ctrl.setPageIcon(page.id, icon);
                  },
                  onPickCover: () async {
                    final cov = await showOutlineCoverPicker(
                      context,
                      onPickImage: () => unawaited(_pickCoverImage()),
                    );
                    if (cov != null) await ctrl.setPageCover(page.id, cov);
                  },
                  onOpenTemplatePicker: () async {
                    final tpl = await showOutlineTemplatePicker(context);
                    if (tpl != null) {
                      if (isEmptyPage) {
                        await ctrl.applyTemplateToActivePage(tpl, zh: _zh);
                      } else {
                        await ctrl.createPageFromTemplate(
                          tpl,
                          zh: _zh,
                          parentId: page.parentId,
                        );
                      }
                    }
                  },
                ),
                footer: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    OutlineSubPagesStrip(
                      childrenPages: ctrl.childPagesOf(page.id),
                      readOnly: ctrl.readOnly || ctrl.readMode,
                      onOpenPage: (id) =>
                          unawaited(_selectPageWithFeedback(id)),
                      onAddSubPage: () =>
                          unawaited(ctrl.createPage(parentId: page.id)),
                    ),
                    GestureDetector(
                      key: const ValueKey('outline-bottom-tap-area'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        ctrl.dismissOverlays();
                        if (!ctrl.readOnly && !ctrl.readMode) {
                          if (blocks.isEmpty || !blocks.last.isTextual) {
                            ctrl.insertBlockAfter(blocks.length - 1);
                          } else {
                            ctrl.focusBlock(
                              blocks.last.id,
                              offset: blocks.last.text.length,
                            );
                          }
                        }
                      },
                      child: SizedBox(height: footerTapHeight),
                    ),
                  ],
                ),
                itemCount: blocks.length,
                itemBuilder: (context, i) {
                  final b = blocks[i];
                  return KeyedSubtree(
                    key: ValueKey('outline-block-${b.id}'),
                    child: RepaintBoundary(
                      key: _blockKeys.putIfAbsent(b.id, GlobalKey.new),
                      child: OutlineBlockRow(
                        index: i,
                        block: b,
                        orderedNumber: orderedNumbers[i],
                        controller: ctrl,
                        isFocused: ctrl.focusedBlockId == b.id,
                        isActiveFind: activeFindBlockIdx == i,
                        onWikiLinkTap: (t) => unawaited(_handleWikiLinkTap(t)),
                        onLinkTap: (u) => unawaited(_handleLinkTap(u)),
                        onOpenPage: (id) => unawaited(
                          _selectPageWithFeedback(
                            id,
                            warnIfTrashedOrMissing: true,
                          ),
                        ),
                        onOpenAttachment: (u, n, m) =>
                            unawaited(_openAttachment(u, n, m)),
                        onCopyFeedback: () =>
                            showPlainSnackBar(context, l10n.outlineCodeCopied),
                        onJumpToBlock: _jumpToBlock,
                        onOverlayNavigate: _navigateOverlay,
                        onOverlaySelect: _selectHighlightedOverlay,
                        onActiveControllerChanged: (tc, {previous}) {
                          if (tc != null) {
                            _activeTextCtrl = tc;
                          } else if (previous == null ||
                              identical(_activeTextCtrl, previous)) {
                            _activeTextCtrl = null;
                          }
                        },
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        PositionedDirectional(
          start: 16,
          end: 16,
          top: 8,
          bottom: 12,
          child: IgnorePointer(
            ignoring: ctrl.slashTrigger == null,
            child: Align(
              alignment: AlignmentDirectional.bottomStart,
              child: MeowoReveal(
                visible: ctrl.slashTrigger != null,
                enterDuration: MeowoMotion.enterFast,
                exitDuration: MeowoMotion.exitFast,
                slideOffset: const Offset(0, 0.08),
                alignment: AlignmentDirectional.bottomStart,
                child: TextFieldTapRegion(
                  child: OutlineSlashPalette(
                    query: ctrl.slashTrigger?.query ?? '',
                    selectedIndex: _overlaySelectedIndex,
                    onSelect: (item) => unawaited(_handleSlashSelect(item)),
                    onDismiss: ctrl.dismissOverlays,
                  ),
                ),
              ),
            ),
          ),
        ),
        PositionedDirectional(
          start: 16,
          end: 16,
          top: 8,
          bottom: 12,
          child: IgnorePointer(
            ignoring: ctrl.wikiTrigger == null,
            child: Align(
              alignment: AlignmentDirectional.bottomStart,
              child: MeowoReveal(
                visible: ctrl.wikiTrigger != null,
                enterDuration: MeowoMotion.enterFast,
                exitDuration: MeowoMotion.exitFast,
                slideOffset: const Offset(0, 0.08),
                alignment: AlignmentDirectional.bottomStart,
                child: TextFieldTapRegion(
                  child: OutlineWikiPopup(
                    query: ctrl.wikiTrigger?.query ?? '',
                    pages: ctrl.activePages,
                    selectedIndex: _overlaySelectedIndex,
                    onSelect: ctrl.applyWikiSuggestion,
                    onCreate: (title) =>
                        unawaited(_createAndApplyWikiSuggestion(title)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
      },
    );
  }
}
