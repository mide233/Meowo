import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../platform/export_target.dart';
import '../../ui/confirm_dialog.dart';
import '../../ui/error_feedback.dart';
import '../../ui/home_chrome.dart';
import '../../ui/input_dialog.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import '../editor/document_nav_sheet.dart';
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
    this.initialPageId,
  });

  final EditorController editorController;
  final OutlineController controller;
  final WorkspaceController workspace;
  final Widget? leadingTabsSlot;
  final String? initialPageId;

  @override
  State<OutlineScreen> createState() => OutlineScreenState();
}

class OutlineScreenState extends State<OutlineScreen> {
  static const String _navTabSettingKey = 'editor.navPanelTab';

  final ScrollController _scrollCtrl = ScrollController();
  final TextEditingController _findCtrl = TextEditingController();
  final TextEditingController _replaceCtrl = TextEditingController();
  OutlineTextEditingController? _activeTextCtrl;
  bool _navPanelOpen = false;
  bool _navPanelUserToggled = false;
  double _lastLayoutWidth = 0;
  late DocumentNavTab _navPanelTab = _loadRememberedNavTab();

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
    _scrollCtrl.dispose();
    _findCtrl.dispose();
    _replaceCtrl.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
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
      onSelectOutlinePage: (id) => unawaited(ctrl.selectPage(id)),
      onJumpOutlineBlock: (idx) {
        if (idx >= 0 && idx < ctrl.blocks.length) {
          ctrl.focusBlock(ctrl.blocks[idx].id, offset: 0);
        }
      },
      onOpenOutlineBacklink: (docId, outlinePageId) {
        if (docId == ctrl.documentId && outlinePageId != null) {
          unawaited(ctrl.selectPage(outlinePageId));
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

  void _applyFormatMarker(String marker) {
    final tc = _activeTextCtrl;
    if (tc == null || ctrl.focusedBlockId == null) return;
    final idx = ctrl.blocks.indexWhere((b) => b.id == ctrl.focusedBlockId);
    if (idx < 0) return;
    final next = toggleInlineMarker(tc.value, marker);
    tc.value = next;
    ctrl.updateBlockText(
      idx,
      next.text,
      cursorOffset: next.selection.baseOffset,
      applyInputRules: false,
    );
  }

  Future<void> _insertLinkDialog() async {
    final tc = _activeTextCtrl;
    final idx = ctrl.focusedBlockId == null
        ? -1
        : ctrl.blocks.indexWhere((b) => b.id == ctrl.focusedBlockId);
    final url = await showTextInputDialog(
      context,
      title: _zh ? '插入链接' : 'Insert link',
      hintText: 'https://...',
      confirmLabel: _zh ? '插入' : 'Insert',
    );
    if (url == null || url.trim().isEmpty || !mounted) return;
    if (tc != null && idx >= 0) {
      final next = applyInlineLink(tc.value, url.trim());
      tc.value = next;
      ctrl.updateBlockText(
        idx,
        next.text,
        cursorOffset: next.selection.baseOffset,
        applyInputRules: false,
      );
    }
  }

  Future<void> _handleSlashSelect(OutlineSlashItem item) async {
    final trig = ctrl.slashTrigger;
    final afterIdx = trig?.blockIndex ?? ctrl.blocks.length - 1;
    if (item.isSpecialAction) {
      ctrl.dismissOverlays();
      switch (item.specialId) {
        case 'image':
          await _pickAndInsertImage(afterIndex: afterIdx);
        case 'attachment':
          await _pickAndInsertAttachment(afterIndex: afterIdx);
        case 'subpage':
          final title = await showTextInputDialog(
            context,
            title: _zh ? '新建并嵌入子页面' : 'New embedded sub-page',
            hintText: _zh ? '页面标题' : 'Page title',
            confirmLabel: _zh ? '创建' : 'Create',
          );
          if (title != null && title.trim().isNotEmpty) {
            await ctrl.insertSubPageEmbed(afterIdx, title.trim());
          }
      }
      return;
    }
    ctrl.applySlashCommand(item.kind, calloutVariant: item.calloutVariant);
  }

  Future<void> _pickAndInsertImage({int? afterIndex}) async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Images',
          extensions: ['png', 'jpg', 'jpeg', 'webp', 'gif'],
        ),
      ],
    );
    if (file == null) return;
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
  }

  Future<void> _pickAndInsertAttachment({int? afterIndex}) async {
    final file = await openFile();
    if (file == null) return;
    await ctrl.insertAttachmentFromFile(
      file.path,
      name: file.name,
      mime: file.mimeType ?? 'application/octet-stream',
      afterIndex: afterIndex,
    );
  }

  Future<void> _pickCoverImage() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Images',
          extensions: ['png', 'jpg', 'jpeg', 'webp'],
        ),
      ],
    );
    if (file == null) return;
    final ext = file.name.split('.').last.toLowerCase();
    final mime = (ext == 'jpg' || ext == 'jpeg') ? 'image/jpeg' : 'image/png';
    await ctrl.setCoverFromFile(file.path, mime);
  }

  Future<void> _openAttachment(String url, String name, String mime) async {
    if (!url.startsWith('meowo-blob://')) return;
    final sha = url.substring('meowo-blob://'.length);
    final path = await ctrl.resolveBlobFilePath(sha);
    if (path == null || !mounted) return;
    await openFileWithSystem(path: path, mime: mime);
  }

  Future<void> _handleWikiLinkTap(String target) async {
    // 1. Check current Outline notebook pages first.
    final norm = target.trim().toLowerCase();
    for (final p in ctrl.activePages) {
      if (p.title.trim().toLowerCase() == norm) {
        await ctrl.selectPage(p.id);
        return;
      }
    }
    // 2. Fallback to workspace-wide wiki-link navigation.
    if (!mounted) return;
    await openOrCreateWikiLink(context, widget.workspace, target);
  }

  Future<void> _handleLinkTap(String href) async {
    if (href.startsWith('http://') || href.startsWith('https://')) {
      await openExternalUrl(href);
    }
  }

  Future<void> _exportMarkdown() async {
    final dest = await chooseExportDestination(
      suggestedName: '${ctrl.meta.title}.md',
      mime: 'text/markdown',
    );
    if (dest == null || !mounted) return;
    try {
      final flushed = await ctrl.flush();
      if (!flushed) {
        await discardExportDestination(dest);
        if (mounted) {
          showPlainSnackBar(
            context,
            ctrl.saveError ?? (_zh ? '保存失败，已取消导出' : 'Save failed; export cancelled'),
          );
        }
        return;
      }
      ctrl.repository.exportMarkdown(
        ctrl.documentId,
        dest.filePath,
        overwrite: true,
      );
      await commitExportDestination(dest);
      if (mounted) {
        showPlainSnackBar(context, _zh ? '已导出 Markdown' : 'Markdown exported');
      }
    } catch (e) {
      await discardExportDestination(dest);
      if (mounted) showPlainSnackBar(context, e.toString());
    }
  }

  Future<void> _exportTree() async {
    final dir = await getDirectoryPath();
    if (dir == null || !mounted) return;
    try {
      final flushed = await ctrl.flush();
      if (!flushed) {
        if (mounted) {
          showPlainSnackBar(
            context,
            ctrl.saveError ?? (_zh ? '保存失败，已取消导出' : 'Save failed; export cancelled'),
          );
        }
        return;
      }
      final res = ctrl.repository.exportOutlineMarkdownTree(
        ctrl.documentId,
        dir,
        overwrite: true,
      );
      if (mounted) {
        showPlainSnackBar(
          context,
          _zh
              ? '已导出 ${res.exportedPages} 篇页面与 ${res.exportedBlobs} 个附件'
              : 'Exported ${res.exportedPages} pages & ${res.exportedBlobs} assets',
        );
      }
    } catch (e) {
      if (mounted) showPlainSnackBar(context, e.toString());
    }
  }

  Future<void> _importTree() async {
    final dir = await getDirectoryPath();
    if (dir == null || !mounted) return;
    try {
      final flushed = await ctrl.flush();
      if (!flushed) {
        if (mounted) {
          showPlainSnackBar(
            context,
            ctrl.saveError ?? (_zh ? '保存失败，已取消导入' : 'Save failed; import cancelled'),
          );
        }
        return;
      }
      final res = ctrl.repository.importOutlineMarkdownTree(
        dir,
        documentId: ctrl.documentId,
      );
      await ctrl.initialize();
      if (mounted) {
        showPlainSnackBar(
          context,
          _zh
              ? '已导入 ${res.importedPages} 篇页面'
              : 'Imported ${res.importedPages} pages',
        );
      }
    } catch (e) {
      if (mounted) showPlainSnackBar(context, e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final zh = _zh;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            ctrl.setFindOpen(true),
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): () =>
            ctrl.setFindOpen(true),
        const SingleActivator(LogicalKeyboardKey.keyB, control: true): () =>
            _applyFormatMarker('**'),
        const SingleActivator(LogicalKeyboardKey.keyB, meta: true): () =>
            _applyFormatMarker('**'),
        const SingleActivator(LogicalKeyboardKey.keyI, control: true): () =>
            _applyFormatMarker('*'),
        const SingleActivator(LogicalKeyboardKey.keyI, meta: true): () =>
            _applyFormatMarker('*'),
        const SingleActivator(LogicalKeyboardKey.keyE, control: true): () =>
            _applyFormatMarker('`'),
        const SingleActivator(LogicalKeyboardKey.keyE, meta: true): () =>
            _applyFormatMarker('`'),
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
            unawaited(_insertLinkDialog()),
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () =>
            unawaited(_insertLinkDialog()),
        const SingleActivator(LogicalKeyboardKey.keyS, control: true, shift: true):
            () => _applyFormatMarker('~~'),
        const SingleActivator(LogicalKeyboardKey.keyH, control: true, shift: true):
            () => _applyFormatMarker('=='),
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): ctrl.undo,
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): ctrl.undo,
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true):
            ctrl.redo,
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true):
            ctrl.redo,
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          _lastLayoutWidth = constraints.maxWidth;
          final availableWidth = constraints.maxWidth;
          final wide = availableWidth >= 880;
          final canDock = _canDockNavPanel(availableWidth);
          final navOpen =
              canDock && _effectiveNavPanelOpen(availableWidth: availableWidth);
          final panelWidth = availableWidth >= 1040 ? 312.0 : 288.0;
          final isRtl = Directionality.of(context) == TextDirection.rtl;
          final startInset = isRtl
              ? MediaQuery.paddingOf(context).right
              : MediaQuery.paddingOf(context).left;
          final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;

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
                              unawaited(ctrl.selectPage(id)),
                          onJumpOutlineBlock: (idx) {
                            if (idx >= 0 && idx < ctrl.blocks.length) {
                              ctrl.focusBlock(ctrl.blocks[idx].id, offset: 0);
                            }
                          },
                          onOpenOutlineBacklink: (docId, outlinePageId) {
                            if (docId == ctrl.documentId &&
                                outlinePageId != null) {
                              unawaited(ctrl.selectPage(outlinePageId));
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

          return Material(
            color: MeowoSurface.pageColor(scheme),
            child: SafeArea(
              bottom: false,
              child: Column(
                children: [
                  if (widget.leadingTabsSlot != null) widget.leadingTabsSlot!,
                  _buildTopBar(
                    context,
                    wide: wide,
                    navOpen: navOpen,
                    zh: zh,
                  ),
                  if (ctrl.findOpen) _buildFindBar(context, zh),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        dockedNavPanel,
                        Expanded(child: _buildEditorBody(context, zh)),
                      ],
                    ),
                  ),
                  if (!ctrl.readOnly &&
                      !ctrl.readMode &&
                      (keyboardOpen || !wide))
                    OutlineFormatToolbar(
                      zh: zh,
                      canUndo: ctrl.canUndo,
                      canRedo: ctrl.canRedo,
                      onUndo: ctrl.undo,
                      onRedo: ctrl.redo,
                      onInsertSlash: () {
                        final idx = ctrl.focusedBlockId == null
                            ? ctrl.blocks.length - 1
                            : ctrl.blocks.indexWhere(
                                (b) => b.id == ctrl.focusedBlockId,
                              );
                        final safe = idx < 0 ? ctrl.blocks.length - 1 : idx;
                        ctrl.updateBlockText(
                          safe,
                          '${ctrl.blocks[safe].text}/',
                          applyInputRules: false,
                        );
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
                        final picked = await showMeowoAdaptiveSheet<OutlineSlashItem>(
                          context: context,
                          builder: (ctx, _) => SafeArea(
                            child: ListView(
                              shrinkWrap: true,
                              padding: const EdgeInsets.all(12),
                              children: [
                                for (final item in kOutlineSlashItems)
                                  if (!item.isSpecialAction)
                                    ListTile(
                                      dense: true,
                                      leading: Icon(item.icon, size: 19),
                                      title: Text(item.label(zh)),
                                      onTap: () => Navigator.of(ctx).pop(item),
                                    ),
                              ],
                            ),
                          ),
                        );
                        if (picked != null) {
                          final idx = ctrl.blocks.indexWhere(
                            (b) => b.id == ctrl.focusedBlockId,
                          );
                          if (idx >= 0) {
                            ctrl.convertBlockKind(idx, picked.kind);
                            if (picked.calloutVariant != null) {
                              ctrl.setCalloutVariant(idx, picked.calloutVariant!);
                            }
                          }
                        }
                      },
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTopBar(
    BuildContext context, {
    required bool wide,
    required bool navOpen,
    required bool zh,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final crumbs = ctrl.breadcrumbs;
    final saveIcon = switch (ctrl.saveStatus) {
      SaveStatus.saved => Icon(
        Icons.cloud_done_outlined,
        size: 16,
        color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
      ),
      SaveStatus.saving => SizedBox(
        width: 14,
        height: 14,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: scheme.primary,
        ),
      ),
      SaveStatus.failed => IconButton(
        iconSize: 18,
        tooltip: ctrl.saveError ?? (zh ? '保存失败，点击重试' : 'Save failed, retry'),
        icon: Icon(Icons.error_outline_rounded, color: scheme.error),
        onPressed: () => unawaited(ctrl.flush()),
      ),
    };

    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(
          bottom: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.45)),
        ),
      ),
      child: Row(
        children: [
          IconButton(
            iconSize: MeowoIconSize.md,
            tooltip: zh ? '返回资料库' : 'Back to library',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: MeowoControl.toolbarIconConstraints,
            icon: const Icon(Icons.arrow_back, size: MeowoIconSize.md),
            onPressed: () => unawaited(widget.workspace.showLibrary()),
          ),
          IconButton(
            key: const ValueKey('editor-nav-toggle'),
            iconSize: MeowoIconSize.md,
            tooltip: zh ? '页面与目录' : 'Pages & outline',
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
          Expanded(
            flex: 3,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < crumbs.length; i++) ...[
                    if (i > 0)
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                    InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => unawaited(ctrl.selectPage(crumbs[i].id)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 4,
                        ),
                        child: Text(
                          '${crumbs[i].icon.isEmpty ? '' : '${crumbs[i].icon} '}${crumbs[i].title.isEmpty ? (zh ? '无标题' : 'Untitled') : crumbs[i].title}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: i == crumbs.length - 1
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: i == crumbs.length - 1
                                ? scheme.onSurface
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: saveIcon,
          ),
          IconButton(
            iconSize: 19,
            tooltip: ctrl.readMode
                ? (zh ? '切换到编辑' : 'Edit mode')
                : (zh ? '切换到阅读' : 'Read mode'),
            icon: Icon(
              ctrl.readMode ? Icons.edit_outlined : Icons.menu_book_outlined,
              color: ctrl.readMode ? scheme.primary : null,
            ),
            onPressed: () => ctrl.setReadMode(!ctrl.readMode),
          ),
          if (wide)
            IconButton(
              iconSize: 19,
              tooltip: ctrl.fullWidth
                  ? (zh ? '标准页宽' : 'Readable width')
                  : (zh ? '全宽' : 'Full width'),
              icon: Icon(
                ctrl.fullWidth
                    ? Icons.unfold_less_rounded
                    : Icons.unfold_more_rounded,
              ),
              onPressed: () => ctrl.setFullWidth(!ctrl.fullWidth),
            ),
          IconButton(
            iconSize: 19,
            tooltip: zh ? '页内查找' : 'Find',
            icon: const Icon(Icons.search_rounded),
            onPressed: () => ctrl.setFindOpen(!ctrl.findOpen),
          ),
          PopupMenuButton<String>(
            iconSize: 20,
            onSelected: (v) async {
              final page = ctrl.activePage;
              switch (v) {
                case 'pin':
                  if (page != null) await ctrl.togglePinPage(page.id);
                case 'tpl':
                  final messenger = ScaffoldMessenger.of(context);
                  final ok = await ctrl.saveActivePageAsTemplate();
                  if (mounted) {
                    messenger.showSnackBar(
                      SnackBar(
                        content: Text(
                          ok
                              ? (zh ? '已保存为模板' : 'Saved as template')
                              : (ctrl.saveError ??
                                    (zh ? '保存失败，请重试' : 'Save failed, please retry')),
                        ),
                      ),
                    );
                  }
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
                      title: zh ? '移到回收站？' : 'Move to trash?',
                      content: Text(
                        zh
                            ? '该页面及其子页面将移入回收站。'
                            : 'This page and its sub-pages will be moved to trash.',
                      ),
                      confirmLabel: zh ? '移到回收站' : 'Move to trash',
                      destructive: true,
                    );
                    if (ok) await ctrl.trashPage(page.id);
                  }
              }
            },
            itemBuilder: (_) => [
              if (!ctrl.readOnly && ctrl.activePage != null) ...[
                PopupMenuItem(
                  value: 'pin',
                  child: Text(
                    ctrl.activePage!.pinned
                        ? (zh ? '取消置顶' : 'Unpin page')
                        : (zh ? '置顶页面' : 'Pin page'),
                  ),
                ),
                PopupMenuItem(
                  value: 'tpl',
                  child: Text(zh ? '另存为模板' : 'Save as template'),
                ),
                const PopupMenuDivider(),
              ],
              PopupMenuItem(
                value: 'exp_md',
                child: Text(zh ? '导出 Markdown' : 'Export Markdown'),
              ),
              PopupMenuItem(
                value: 'exp_tree',
                child: Text(zh ? '导出 Markdown 目录' : 'Export Markdown Folder'),
              ),
              if (!ctrl.readOnly) ...[
                PopupMenuItem(
                  value: 'imp_tree',
                  child: Text(zh ? '导入 Markdown 目录' : 'Import Markdown Folder'),
                ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'trash',
                  child: Text(
                    zh ? '移到回收站' : 'Move page to trash',
                    style: TextStyle(color: scheme.error),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFindBar(BuildContext context, bool zh) {
    final scheme = Theme.of(context).colorScheme;
    final count = ctrl.findMatches.length;
    final idxLabel = count == 0 ? '0/0' : '${ctrl.findActiveIndex + 1}/$count';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.4)),
        ),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 180,
            child: TextField(
              controller: _findCtrl,
              autofocus: true,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                hintText: zh ? '查找...' : 'Find...',
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onChanged: ctrl.setFindQuery,
            ),
          ),
          Text(
            idxLabel,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          IconButton(
            iconSize: 18,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            icon: const Icon(Icons.keyboard_arrow_up_rounded),
            onPressed: ctrl.prevFindMatch,
          ),
          IconButton(
            iconSize: 18,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            icon: const Icon(Icons.keyboard_arrow_down_rounded),
            onPressed: ctrl.nextFindMatch,
          ),
          if (!ctrl.readOnly && !ctrl.readMode) ...[
            SizedBox(
              width: 140,
              child: TextField(
                controller: _replaceCtrl,
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: zh ? '替换为...' : 'Replace...',
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            ),
            TextButton(
              onPressed: () => ctrl.replaceActiveMatch(_replaceCtrl.text),
              child: Text(zh ? '替换' : 'Replace'),
            ),
            TextButton(
              onPressed: () => ctrl.replaceAllMatches(_replaceCtrl.text),
              child: Text(zh ? '全部' : 'All'),
            ),
          ],
          IconButton(
            iconSize: 18,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            icon: const Icon(Icons.close_rounded),
            onPressed: () => ctrl.setFindOpen(false),
          ),
        ],
      ),
    );
  }

  Widget _buildEditorBody(BuildContext context, bool zh) {
    if (ctrl.loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.5));
    }
    if (ctrl.loadError != null) {
      return Center(child: Text(ctrl.loadError!));
    }
    final page = ctrl.activePage;
    if (page == null) {
      return Center(
        child: FilledButton.icon(
          icon: const Icon(Icons.add_rounded),
          label: Text(zh ? '新建第一篇页面' : 'Create first page'),
          onPressed: ctrl.readOnly ? null : () => unawaited(ctrl.createPage()),
        ),
      );
    }

    final blocks = ctrl.blocks;
    final orderedNumbers = computeOrderedListNumbers(blocks);
    final activeFindBlockIdx =
        ctrl.findOpen && ctrl.findMatches.isNotEmpty
            ? ctrl.findMatches[ctrl.findActiveIndex].blockIndex
            : -1;
    final maxW = ctrl.fullWidth ? double.infinity : 780.0;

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
                  zh: zh,
                  onPickIcon: () async {
                    final icon = await showOutlineEmojiPicker(context, zh: zh);
                    if (icon != null) await ctrl.setPageIcon(page.id, icon);
                  },
                  onPickCover: () async {
                    final cov = await showOutlineCoverPicker(
                      context,
                      zh: zh,
                      onPickImage: () => unawaited(_pickCoverImage()),
                    );
                    if (cov != null) await ctrl.setPageCover(page.id, cov);
                  },
                  onOpenTemplatePicker: () async {
                    final tpl = await showOutlineTemplatePicker(context, zh: zh);
                    if (tpl != null) {
                      await ctrl.createPageFromTemplate(
                        tpl,
                        zh: zh,
                        parentId: page.parentId,
                      );
                    }
                  },
                ),
                footer: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    OutlineSubPagesStrip(
                      childrenPages: ctrl.childPagesOf(page.id),
                      zh: zh,
                      readOnly: ctrl.readOnly,
                      onOpenPage: (id) => unawaited(ctrl.selectPage(id)),
                      onAddSubPage: () =>
                          unawaited(ctrl.createPage(parentId: page.id)),
                    ),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        ctrl.dismissOverlays();
                        if (!ctrl.readOnly && !ctrl.readMode && blocks.isNotEmpty) {
                          ctrl.focusBlock(blocks.last.id);
                        }
                      },
                      child: const SizedBox(height: 120),
                    ),
                  ],
                ),
                itemCount: blocks.length,
                itemBuilder: (context, i) {
                  final b = blocks[i];
                  return KeyedSubtree(
                    key: ValueKey('outline-block-${b.id}'),
                    child: OutlineBlockRow(
                      index: i,
                      block: b,
                      orderedNumber: orderedNumbers[i],
                      controller: ctrl,
                      zh: zh,
                      isFocused: ctrl.focusedBlockId == b.id,
                      isActiveFind: activeFindBlockIdx == i,
                      onWikiLinkTap: (t) => unawaited(_handleWikiLinkTap(t)),
                      onLinkTap: (u) => unawaited(_handleLinkTap(u)),
                      onOpenPage: (id) => unawaited(ctrl.selectPage(id)),
                      onOpenAttachment: (u, n, m) =>
                          unawaited(_openAttachment(u, n, m)),
                      onCopyFeedback: () => showPlainSnackBar(
                        context,
                        zh ? '已复制代码' : 'Code copied',
                      ),
                      onActiveControllerChanged: (tc) => _activeTextCtrl = tc,
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        if (ctrl.slashTrigger != null)
          Positioned(
            left: 24,
            bottom: 16,
            child: OutlineSlashPalette(
              query: ctrl.slashTrigger!.query,
              zh: zh,
              onSelect: (item) => unawaited(_handleSlashSelect(item)),
              onDismiss: ctrl.dismissOverlays,
            ),
          ),
        if (ctrl.wikiTrigger != null)
          Positioned(
            left: 24,
            bottom: 16,
            child: OutlineWikiPopup(
              query: ctrl.wikiTrigger!.query,
              pages: ctrl.activePages,
              zh: zh,
              onSelect: ctrl.applyWikiSuggestion,
              onCreate: (title) async {
                final created = await ctrl.createPage(
                  parentId: page.id,
                  title: title,
                  openAfter: false,
                );
                if (created != null) {
                  ctrl.applyWikiSuggestion(created.title);
                }
              },
            ),
          ),
      ],
    );
  }
}
