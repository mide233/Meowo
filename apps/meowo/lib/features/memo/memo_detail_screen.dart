import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../data/export_models.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../platform/export_target.dart';
import '../../ui/anchored_menu.dart';
import '../../ui/controls.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import 'memo_controller.dart';
import 'memo_screen.dart';

class MemoDetailScreen extends StatefulWidget {
  const MemoDetailScreen({
    super.key,
    required this.workspace,
    required this.memoId,
  });

  final WorkspaceController workspace;
  final String memoId;

  @override
  State<MemoDetailScreen> createState() => _MemoDetailScreenState();
}

class _MemoDetailScreenState extends State<MemoDetailScreen> {
  final TextEditingController _basic = TextEditingController();
  final TextEditingController _detail = TextEditingController();
  final FocusNode _basicFocus = FocusNode();
  final FocusNode _detailFocus = FocusNode();

  MemoItemModel? _memo;
  bool _previewMode = false;
  bool _dirty = false;
  bool _saving = false;
  bool _saveFailed = false;
  Timer? _debounce;

  MemoController get memoController => widget.workspace.memoController;
  bool get _readOnly => memoController.readOnly;

  TextEditingController get _activeEditor =>
      _basicFocus.hasFocus ? _basic : _detail;

  @override
  void initState() {
    super.initState();
    _loadMemo();
    memoController.addListener(_onControllerUpdated);
  }

  void _loadMemo() {
    final existing =
        memoController.memoById(widget.memoId) ??
        widget.workspace.repository.getMemo(widget.memoId);
    _memo = existing;
    _basic.text = existing.basicMarkdown;
    _detail.text = existing.detailMarkdown;
  }

  void _onControllerUpdated() {
    if (!mounted) return;
    final latest = memoController.memoById(widget.memoId);
    if (latest != null) {
      setState(() {
        _memo = latest;
        if (!_dirty) {
          if (_basic.text != latest.basicMarkdown) {
            _basic.text = latest.basicMarkdown;
          }
          if (_detail.text != latest.detailMarkdown) {
            _detail.text = latest.detailMarkdown;
          }
        }
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    memoController.removeListener(_onControllerUpdated);
    if (_dirty && !_readOnly) {
      _saveSync();
    }
    _basic.dispose();
    _detail.dispose();
    _basicFocus.dispose();
    _detailFocus.dispose();
    super.dispose();
  }

  void _scheduleSave() {
    if (_readOnly) return;
    _dirty = true;
    _saveFailed = false;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 550), () {
      _saveSync();
    });
    if (mounted) setState(() {});
  }

  bool _saveSync() {
    final current = _memo;
    if (current == null || _readOnly || !_dirty) return true;
    _debounce?.cancel();
    if (mounted) setState(() => _saving = true);
    try {
      final updated = memoController.updateMemo(
        id: current.id,
        basicMarkdown: _basic.text,
        detailMarkdown: _detail.text,
      );
      _memo = updated;
      _dirty = false;
      _saveFailed = false;
      if (mounted) setState(() => _saving = false);
      return true;
    } catch (error) {
      _saveFailed = true;
      if (mounted) {
        setState(() => _saving = false);
        final msg = describeError(context.l10n, error);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(msg)));
      }
      return false;
    }
  }

  void _wrapSelection(String prefix, String suffix, String placeholder) {
    final ctrl = _activeEditor;
    final value = ctrl.value;
    final text = value.text;
    final sel = value.selection;
    final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final end = sel.isValid ? sel.end.clamp(start, text.length) : text.length;
    final selected = text.substring(start, end);
    final inner = selected.isEmpty ? placeholder : selected;
    final nextText =
        '${text.substring(0, start)}$prefix$inner$suffix${text.substring(end)}';
    ctrl.value = TextEditingValue(
      text: nextText,
      selection: TextSelection(
        baseOffset: start + prefix.length,
        extentOffset: start + prefix.length + inner.length,
      ),
    );
    _scheduleSave();
  }

  void _prefixLine(String prefix) {
    final ctrl = _activeEditor;
    final value = ctrl.value;
    final text = value.text;
    final sel = value.selection;
    final cursor = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final lineStart =
        cursor == 0 ? 0 : (text.lastIndexOf('\n', cursor - 1) + 1);
    final nextText =
        '${text.substring(0, lineStart)}$prefix${text.substring(lineStart)}';
    ctrl.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: cursor + prefix.length),
    );
    _scheduleSave();
  }

  Future<void> _addAsset({required bool toDetail, required bool imageOnly}) async {
    final current = _memo;
    if (current == null || _readOnly) return;
    if (!_saveSync()) return;
    PickedFile? picked;
    try {
      picked = await pickFileForImport(
        mimeTypes: imageOnly
            ? const ['image/png', 'image/jpeg', 'image/webp', 'image/gif']
            : null,
        extensions: imageOnly
            ? const ['png', 'jpg', 'jpeg', 'webp', 'gif']
            : null,
      );
      if (picked == null || !mounted) return;
      final latest = memoController.memoById(current.id) ?? current;
      final isImg = imageOnly || picked.mime.startsWith('image/');
      final updated = await memoController.addAssetToMemo(
        latest,
        picked,
        toDetail: toDetail,
        isImage: isImg,
      );
      if (!mounted) return;
      setState(() => _memo = updated);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(describeError(context.l10n, error))));
    } finally {
      if (picked != null) await discardPickedFile(picked);
    }
  }

  Future<void> _removeAsset(MemoAssetRef asset, {required bool fromDetail}) async {
    final current = _memo;
    if (current == null || _readOnly) return;
    if (!_saveSync()) return;
    try {
      final latest = memoController.memoById(current.id) ?? current;
      final updated = await memoController.removeAssetFromMemo(
        latest,
        asset.assetId,
        fromDetail: fromDetail,
      );
      if (!mounted) return;
      setState(() => _memo = updated);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(describeError(context.l10n, error))));
    }
  }

  Future<void> _exportMarkdown() async {
    final current = _memo;
    if (current == null) return;
    if (!_saveSync()) return;
    final l10n = context.l10n;
    ExportDestination? dest;
    var committed = false;
    try {
      dest = await chooseExportDestination(
        suggestedName: notesMarkdownFileName(
          _basic.text.split('\n').first.trim().isNotEmpty
              ? _basic.text.split('\n').first.trim()
              : 'memo',
        ),
        mime: 'text/markdown',
      );
      if (dest == null || !mounted) return;
      await widget.workspace.exportMarkdown(
        current.documentId,
        dest.filePath,
        overwrite: dest.exists,
      );
      await commitExportDestination(dest);
      committed = true;
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(l10n.exportMeowoSuccess(dest.userVisiblePath)),
          ),
        );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(describeError(l10n, error))));
    } finally {
      if (dest != null && !committed) {
        await discardExportDestination(dest);
      }
    }
  }

  Future<void> _openCanvas() async {
    final current = _memo;
    if (current == null) return;
    if (!_saveSync()) return;
    Navigator.of(context).pop();
    await widget.workspace.openDocument(current.documentId);
  }

  Future<void> _promoteToNote() async {
    final current = _memo;
    if (current == null || _readOnly) return;
    if (!_saveSync()) return;
    final l10n = context.l10n;
    try {
      memoController.promoteMemoToNote(current.id);
      await widget.workspace.refresh(reloadReadingProgress: false, silent: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.memoPromotedSuccess)));
      Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(describeError(l10n, error))));
    }
  }

  Future<void> _deleteMemo() async {
    final current = _memo;
    if (current == null || _readOnly) return;
    final l10n = context.l10n;
    final ok = await showMeowoDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.memoDelete),
        content: Text(l10n.memoDeleteConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.cancel),
          ),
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
    if (ok != true || !mounted) return;
    _dirty = false;
    memoController.deleteMemo(current.id);
    Navigator.of(context).pop();
  }

  Widget _buildFormatToolbar(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    Widget chip(String label, VoidCallback onTap, {IconData? icon}) {
      return Padding(
        padding: const EdgeInsets.only(right: 5),
        child: Material(
          color: MeowoSurface.blockColor(scheme),
          borderRadius: BorderRadius.circular(9),
          child: InkWell(
            borderRadius: BorderRadius.circular(9),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 15, color: scheme.onSurface),
                    const SizedBox(width: 4),
                  ],
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: MeowoSurface.cardColor(scheme),
        border: Border(
          bottom: BorderSide(color: MeowoSurface.dividerColor(scheme), width: 0.75),
        ),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        children: [
          chip('H1', () => _prefixLine('# ')),
          chip('H2', () => _prefixLine('## ')),
          chip('B', () => _wrapSelection('**', '**', 'bold')),
          chip('I', () => _wrapSelection('*', '*', 'italic')),
          chip('~~', () => _wrapSelection('~~', '~~', 'text')),
          chip('</>', () => _wrapSelection('`', '`', 'code')),
          chip('>', () => _prefixLine('> ')),
          chip('•', () => _prefixLine('- ')),
          chip('☑', () => _prefixLine('- [ ] ')),
          chip(r'$x$', () => _wrapSelection(r'$', r'$', r'E=mc^2')),
          chip(
            '⊞',
            () => _prefixLine('| Col 1 | Col 2 |\n| --- | --- |\n| A | B |\n'),
          ),
          chip(
            l10n.memoAddImage,
            () => _addAsset(toDetail: !_basicFocus.hasFocus, imageOnly: true),
            icon: Icons.image_outlined,
          ),
          chip(
            l10n.memoAddAttachment,
            () => _addAsset(toDetail: !_basicFocus.hasFocus, imageOnly: false),
            icon: Icons.attach_file,
          ),
        ],
      ),
    );
  }

  Widget _buildAssetStrip(
    BuildContext context, {
    required String documentId,
    required List<MemoAssetRef> assets,
    required bool isDetail,
  }) {
    final l10n = context.l10n;
    final images = assets.where((a) => a.isImage).toList(growable: false);
    final files = assets.where((a) => !a.isImage).toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (images.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final img in images)
                MemoImageThumbTile(
                  documentId: documentId,
                  asset: img,
                  controller: memoController,
                  size: 104,
                  onRemove: _readOnly
                      ? null
                      : () => _removeAsset(img, fromDetail: isDetail),
                ),
            ],
          ),
        ],
        if (files.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final file in files)
                InputChip(
                  avatar: const Icon(Icons.attach_file, size: 15),
                  label: Text(
                    file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onPressed: () =>
                      unawaited(memoController.openMemoAsset(documentId, file)),
                  onDeleted: _readOnly
                      ? null
                      : () => _removeAsset(file, fromDetail: isDetail),
                ),
            ],
          ),
        ],
        if (!_readOnly) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                key: ValueKey('memo-add-image-${isDetail ? 'detail' : 'basic'}'),
                onPressed: () => _addAsset(toDetail: isDetail, imageOnly: true),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                icon: const Icon(Icons.image_outlined, size: 16),
                label: Text(l10n.memoAddImage),
              ),
              OutlinedButton.icon(
                key: ValueKey('memo-add-file-${isDetail ? 'detail' : 'basic'}'),
                onPressed: () => _addAsset(toDetail: isDetail, imageOnly: false),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                icon: const Icon(Icons.attach_file, size: 16),
                label: Text(l10n.memoAddAttachment),
              ),
            ],
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final memo = _memo;
    if (memo == null) {
      return Scaffold(appBar: AppBar());
    }

    return PopScope(
      canPop: !_dirty && !_saveFailed,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_saveSync() && mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        backgroundColor: MeowoSurface.pageColor(scheme),
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () {
              if (_saveSync() && mounted) Navigator.of(context).pop();
            },
          ),
          title: Row(
            children: [
              Flexible(
                child: Text(
                  l10n.memoDetailTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (_saving) ...[
                const SizedBox(width: 8),
                Text(
                  l10n.memoSaving,
                  style: MeowoType.captionStyle(scheme.onSurfaceVariant),
                ),
              ],
            ],
          ),
          actions: [
            SizedBox(
              width: 132,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: MeowoSegmentedControl<bool>(
                  value: _previewMode,
                  onChanged: (next) {
                    if (next) _saveSync();
                    setState(() => _previewMode = next);
                  },
                  segments: [
                    MeowoSegment(value: false, label: l10n.memoEditMode),
                    MeowoSegment(value: true, label: l10n.memoPreviewMode),
                  ],
                ),
              ),
            ),
            if (!_readOnly)
              IconButton(
                tooltip: memo.pinned ? l10n.memoUnpin : l10n.memoPin,
                icon: Icon(
                  memo.pinned ? Icons.push_pin : Icons.push_pin_outlined,
                  color: memo.pinned ? scheme.primary : null,
                ),
                onPressed: () {
                  if (!_saveSync()) return;
                  final updated = memoController.togglePinned(memo);
                  setState(() => _memo = updated);
                },
              ),
            MeowoAnchoredMenuButton<String>(
              icon: const Icon(Icons.more_vert),
              onSelected: (v) {
                switch (v) {
                  case 'copy':
                    final combined = _detail.text.trim().isNotEmpty
                        ? '${_basic.text}\n\n---\n\n${_detail.text}'
                        : _basic.text;
                    unawaited(Clipboard.setData(ClipboardData(text: combined)));
                    ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(SnackBar(content: Text(l10n.copied)));
                  case 'exportMd':
                    unawaited(_exportMarkdown());
                  case 'canvas':
                    unawaited(_openCanvas());
                  case 'promote':
                    unawaited(_promoteToNote());
                  case 'delete':
                    unawaited(_deleteMemo());
                }
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: 'copy',
                  child: Text(l10n.memoCopyMarkdown),
                ),
                PopupMenuItem(
                  value: 'exportMd',
                  child: Text(l10n.exportMarkdown),
                ),
                PopupMenuItem(
                  value: 'canvas',
                  child: Text(l10n.memoOpenCanvas),
                ),
                if (!_readOnly) ...[
                  PopupMenuItem(
                    value: 'promote',
                    child: Text(l10n.memoPromoteToNote),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(
                      l10n.memoDelete,
                      style: TextStyle(color: scheme.error),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
        body: Column(
          children: [
            if (!_previewMode && !_readOnly) _buildFormatToolbar(context),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
                children: [
                  // Section 1: Basic Message Bubble content
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: MeowoSurface.cardColor(scheme),
                      borderRadius: BorderRadius.circular(16),
                      border: MeowoSurface.hairlineBorder(context),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.chat_bubble_outline_rounded,
                              size: 16,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              l10n.memoBasicSection,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: scheme.primary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        if (_previewMode || _readOnly)
                          MarkdownBody(
                            data: _basic.text.trim().isEmpty
                                ? '—'
                                : _basic.text,
                            selectable: true,
                            softLineBreak: true,
                          )
                        else
                          TextField(
                            key: const ValueKey('memo-detail-basic-input'),
                            controller: _basic,
                            focusNode: _basicFocus,
                            minLines: 2,
                            maxLines: 8,
                            onChanged: (_) => _scheduleSave(),
                            decoration: InputDecoration(
                              hintText: l10n.memoBasicHint,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              isDense: true,
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        _buildAssetStrip(
                          context,
                          documentId: memo.documentId,
                          assets: memo.basicAssets,
                          isDetail: false,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  // Section 2: Full single-page Detail Note content
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: MeowoSurface.cardColor(scheme),
                      borderRadius: BorderRadius.circular(16),
                      border: MeowoSurface.hairlineBorder(context),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.article_outlined,
                              size: 16,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              l10n.memoDetailSection,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: scheme.primary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        if (_previewMode || _readOnly)
                          MarkdownBody(
                            data: _detail.text.trim().isEmpty
                                ? '—'
                                : _detail.text,
                            selectable: true,
                            softLineBreak: true,
                          )
                        else
                          TextField(
                            key: const ValueKey('memo-detail-body-input'),
                            controller: _detail,
                            focusNode: _detailFocus,
                            minLines: 8,
                            maxLines: null,
                            onChanged: (_) => _scheduleSave(),
                            decoration: InputDecoration(
                              hintText: l10n.memoDetailHint,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              isDense: true,
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        _buildAssetStrip(
                          context,
                          documentId: memo.documentId,
                          assets: memo.detailAssets,
                          isDetail: true,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
