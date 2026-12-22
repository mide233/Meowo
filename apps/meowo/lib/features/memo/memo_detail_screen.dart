import 'dart:async';
import 'dart:math' as math;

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
import '../../ui/home_chrome.dart';
import '../../ui/motion.dart';
import '../../ui/rich_markdown_view.dart';
import '../../ui/source_ref_chip.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import '../editor/markdown_stats.dart';
import '../editor/math_composer_bar.dart';
import '../editor/wiki_link_helper.dart';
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
  bool _showMathBar = false;
  bool _dirty = false;
  bool _saving = false;
  bool _saveInFlight = false;
  bool _saveFailed = false;
  int _editVersion = 0;
  Timer? _debounce;
  late TextEditingController _lastFocusedEditor = _detail;
  late final Listenable _textStatsListenable = Listenable.merge([
    _basic,
    _detail,
  ]);
  String? _cachedStatsBasic;
  String? _cachedStatsDetail;
  MarkdownStats _cachedStats = const MarkdownStats(
    words: 0,
    characters: 0,
    cjkCharacters: 0,
    readingMinutes: 0,
    headings: [],
  );
  ThemeData? _cachedPreviewTheme;
  MarkdownStyleSheet? _cachedPreviewSheet;

  MarkdownStats _currentStats() {
    final basicText = _basic.text;
    final detailText = _detail.text;
    if (basicText == _cachedStatsBasic && detailText == _cachedStatsDetail) {
      return _cachedStats;
    }
    _cachedStatsBasic = basicText;
    _cachedStatsDetail = detailText;
    final combined = '$basicText\n$detailText'.trim();
    _cachedStats = computeMarkdownStats(combined);
    return _cachedStats;
  }

  MarkdownStyleSheet _previewSheetFor(ThemeData theme) {
    if (_cachedPreviewSheet != null && _cachedPreviewTheme == theme) {
      return _cachedPreviewSheet!;
    }
    final scheme = theme.colorScheme;
    _cachedPreviewTheme = theme;
    _cachedPreviewSheet = MarkdownStyleSheet.fromTheme(theme).copyWith(
      p: MeowoType.bodyStyle(scheme.onSurface).copyWith(height: 1.55),
      codeblockDecoration: BoxDecoration(
        color: MeowoSurface.blockColor(scheme),
        borderRadius: BorderRadius.circular(MeowoRadius.sm),
      ),
    );
    return _cachedPreviewSheet!;
  }

  MemoController get memoController => widget.workspace.memoController;
  bool get _readOnly => memoController.readOnly;

  TextEditingController get _activeEditor =>
      _basicFocus.hasFocus
          ? _basic
          : (_detailFocus.hasFocus ? _detail : _lastFocusedEditor);

  void _onBasicFocusChanged() {
    if (_basicFocus.hasFocus && _lastFocusedEditor != _basic && mounted) {
      setState(() => _lastFocusedEditor = _basic);
    }
  }

  void _onDetailFocusChanged() {
    if (_detailFocus.hasFocus && _lastFocusedEditor != _detail && mounted) {
      setState(() => _lastFocusedEditor = _detail);
    }
  }

  @override
  void initState() {
    super.initState();
    _loadMemo();
    _basicFocus.addListener(_onBasicFocusChanged);
    _detailFocus.addListener(_onDetailFocusChanged);
    memoController.addListener(_onControllerUpdated);
    widget.workspace.registerBackgroundFlushHook(_onBackgroundFlush);
  }

  @override
  void didUpdateWidget(covariant MemoDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspace != widget.workspace) {
      oldWidget.workspace.memoController.removeListener(_onControllerUpdated);
      oldWidget.workspace.unregisterBackgroundFlushHook(_onBackgroundFlush);
      widget.workspace.memoController.addListener(_onControllerUpdated);
      widget.workspace.registerBackgroundFlushHook(_onBackgroundFlush);
    }
  }

  void _onBackgroundFlush() {
    if (_dirty && !_readOnly) {
      _saveSync();
    }
  }

  void _loadMemo() {
    try {
      final existing =
          memoController.memoById(widget.memoId) ??
          widget.workspace.repository.getMemo(widget.memoId);
      _memo = existing;
      _basic.text = existing.basicMarkdown;
      _detail.text = existing.detailMarkdown;
    } catch (_) {
      _memo = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).maybePop();
      });
    }
  }

  void _onControllerUpdated() {
    if (!mounted) return;
    final latest = memoController.memoById(widget.memoId);
    if (latest != null) {
      final prev = _memo;
      final metadataChanged =
          prev == null ||
          prev.pinned != latest.pinned ||
          prev.updatedAt != latest.updatedAt ||
          prev.basicAssets.length != latest.basicAssets.length ||
          prev.detailAssets.length != latest.detailAssets.length;
      if (!metadataChanged) return;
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
    widget.workspace.unregisterBackgroundFlushHook(_onBackgroundFlush);
    _basicFocus.removeListener(_onBasicFocusChanged);
    _detailFocus.removeListener(_onDetailFocusChanged);
    memoController.removeListener(_onControllerUpdated);
    if (_dirty && !_readOnly) {
      _flushOnDispose();
    }
    _basic.dispose();
    _detail.dispose();
    _basicFocus.dispose();
    _detailFocus.dispose();
    super.dispose();
  }

  void _flushOnDispose() {
    final current = _memo;
    if (current == null || _readOnly || !_dirty) return;
    _dirty = false;
    try {
      final updated = widget.workspace.repository.updateMemo(
        id: current.id,
        basicMarkdown: _basic.text,
        detailMarkdown: _detail.text,
      );
      scheduleMicrotask(() {
        memoController.patchMemoInMemory(updated);
      });
    } catch (_) {
      // Best-effort flush during widget teardown.
    }
  }

  void _scheduleSave() {
    if (_readOnly) return;
    final wasClean = !_dirty && !_saveFailed;
    _editVersion++;
    _dirty = true;
    _saveFailed = false;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 550), () {
      unawaited(_saveAsync());
    });
    if (wasClean && mounted) setState(() {});
  }

  Future<void> _saveAsync() async {
    final current = _memo;
    if (current == null || _readOnly || !_dirty || _saveInFlight) return;
    final saveVersion = _editVersion;
    final basicSnapshot = _basic.text;
    final detailSnapshot = _detail.text;
    final memoId = current.id;
    _saveInFlight = true;
    if (mounted) setState(() => _saving = true);
    try {
      final updated = await memoController.updateMemoAsync(
        id: memoId,
        basicMarkdown: basicSnapshot,
        detailMarkdown: detailSnapshot,
      );
      _memo = updated;
      _saveFailed = false;
      if (_editVersion == saveVersion) {
        _dirty = false;
      }
    } catch (error) {
      _saveFailed = true;
      if (mounted) {
        final msg = describeError(context.l10n, error);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(msg)));
      }
    } finally {
      _saveInFlight = false;
      if (mounted) {
        setState(() => _saving = false);
        if (_dirty && _editVersion != saveVersion && !_saveFailed) {
          _debounce?.cancel();
          _debounce = Timer(const Duration(milliseconds: 120), () {
            unawaited(_saveAsync());
          });
        }
      }
    }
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
        ..showSnackBar(
          SnackBar(content: Text(describeError(context.l10n, error))),
        );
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
        ..showSnackBar(
          SnackBar(content: Text(describeError(context.l10n, error))),
        );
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
      if (dest.exists) {
        final confirmed = await showMeowoDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(l10n.exportOverwriteTitle),
            content: SelectableText(l10n.exportOverwriteBody(dest!.filePath)),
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
        if (confirmed != true || !mounted) return;
      }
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
    try {
      final openTab = widget.workspace.tabs
          .where((t) => t.documentId == current.documentId)
          .firstOrNull;
      if (openTab != null) {
        await widget.workspace.closeTab(openTab);
      }
      memoController.deleteMemo(current.id);
      _dirty = false;
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(describeError(context.l10n, error))),
        );
    }
  }

  Future<void> _handleLeave() async {
    if (_saveSync()) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    if (!mounted) return;
    final l10n = context.l10n;
    final discard = await showMeowoDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.saveFailed),
        content: Text(l10n.saveFailedBody),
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
            child: Text(l10n.close),
          ),
        ],
      ),
    );
    if (discard == true && mounted) {
      _dirty = false;
      _saveFailed = false;
      Navigator.of(context).pop();
    }
  }

  Widget _buildBottomFormatToolbar(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    Widget chip(String label, VoidCallback onTap, {IconData? icon}) {
      return Padding(
        padding: const EdgeInsetsDirectional.only(end: 6),
        child: Material(
          color: MeowoSurface.floatingTileColor(scheme),
          borderRadius: BorderRadius.circular(MeowoRadius.xs),
          child: InkWell(
            borderRadius: BorderRadius.circular(MeowoRadius.xs),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: MeowoIconSize.xs, color: scheme.onSurface),
                    if (label.isNotEmpty) const SizedBox(width: 4),
                  ],
                  if (label.isNotEmpty)
                    Text(
                      label,
                      style: MeowoType.captionStyle(
                        scheme.onSurface,
                        weight: FontWeight.w600,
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
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        decoration: BoxDecoration(
          color: MeowoSurface.floatingColor(scheme),
          borderRadius: BorderRadius.circular(MeowoRadius.pill),
          border: MeowoSurface.hairlineBorder(context, strong: true),
          boxShadow: MeowoSurface.elevatedShadows(context),
        ),
        clipBehavior: Clip.antiAlias,
        child: MeowoHorizontalFade(
          fadeColor: MeowoSurface.floatingColor(scheme),
          leadingWidth: 16,
          trailingWidth: 24,
          child: SingleChildScrollView(
            key: const ValueKey('memo-format-toolbar-scroll'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 20, 6),
            child: Row(
              children: [
                chip('H1', () => _prefixLine('# ')),
                chip('H2', () => _prefixLine('## ')),
                chip('B', () => _wrapSelection('**', '**', 'bold')),
                chip('I', () => _wrapSelection('*', '*', 'italic')),
                chip('~~', () => _wrapSelection('~~', '~~', 'text')),
                chip('</>', () => _wrapSelection('`', '`', 'code')),
                chip('>', () => _prefixLine('> ')),
                chip('•', () => _prefixLine('- ')),
                chip(
                  '',
                  () => _prefixLine('- [ ] '),
                  icon: Icons.check_box_outlined,
                ),
                chip(r'$x$', () => _wrapSelection(r'$', r'$', r'E=mc^2')),
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 6),
                  child: FilterChip(
                    key: const ValueKey('memo-math-composer-toggle'),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    showCheckmark: false,
                    selected: _showMathBar,
                    label: Text(
                      '∑ ${l10n.mathComposerToggle}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onSelected: (v) => setState(() => _showMathBar = v),
                  ),
                ),
                chip(
                  '',
                  () => _prefixLine(
                    '| Col 1 | Col 2 |\n| --- | --- |\n| A | B |\n',
                  ),
                  icon: Icons.grid_on_outlined,
                ),
                chip(
                  l10n.memoAddImage,
                  () => _addAsset(
                    toDetail: _activeEditor != _basic,
                    imageOnly: true,
                  ),
                  icon: Icons.image_outlined,
                ),
                chip(
                  l10n.memoAddAttachment,
                  () => _addAsset(
                    toDetail: _activeEditor != _basic,
                    imageOnly: false,
                  ),
                  icon: Icons.attach_file,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAssetAttachments(
    BuildContext context, {
    required String documentId,
    required List<MemoAssetRef> assets,
    required bool isDetail,
  }) {
    final images = assets.where((a) => a.isImage).toList(growable: false);
    final files = assets.where((a) => !a.isImage).toList(growable: false);
    if (images.isEmpty && files.isEmpty) return const SizedBox.shrink();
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
                  avatar: const Icon(Icons.attach_file, size: MeowoIconSize.xs),
                  label: Text(
                    file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onPressed: () async {
                    try {
                      await memoController.openMemoAsset(documentId, file);
                    } catch (error) {
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(
                          SnackBar(
                            content: Text(describeError(context.l10n, error)),
                          ),
                        );
                    }
                  },
                  onDeleted: _readOnly
                      ? null
                      : () => _removeAsset(file, fromDetail: isDetail),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildSectionHeader(
    BuildContext context, {
    required IconData icon,
    required String title,
    required bool isDetail,
  }) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final suffix = isDetail ? 'detail' : 'basic';
    return Row(
      children: [
        Icon(icon, size: MeowoIconSize.xs, color: scheme.primary),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MeowoType.captionStyle(
              scheme.primary,
              weight: FontWeight.w600,
            ),
          ),
        ),
        if (!_readOnly) ...[
          IconButton(
            key: ValueKey('memo-add-image-$suffix'),
            tooltip: l10n.memoAddImage,
            constraints: MeowoControl.cardIconConstraints,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            onPressed: () => _addAsset(toDetail: isDetail, imageOnly: true),
            icon: Icon(
              Icons.image_outlined,
              size: MeowoIconSize.sm,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 2),
          IconButton(
            key: ValueKey('memo-add-file-$suffix'),
            tooltip: l10n.memoAddAttachment,
            constraints: MeowoControl.cardIconConstraints,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            onPressed: () => _addAsset(toDetail: isDetail, imageOnly: false),
            icon: Icon(
              Icons.attach_file,
              size: MeowoIconSize.sm,
              color: scheme.onSurfaceVariant,
            ),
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
      return Scaffold(backgroundColor: MeowoSurface.pageColor(scheme));
    }

    final previewSheet = _previewSheetFor(Theme.of(context));
    final showCompactSwitch =
        MediaQuery.sizeOf(context).width < 400 ||
        MediaQuery.textScalerOf(context).scale(14) > 18;

    return PopScope(
      canPop: !_dirty && !_saveFailed,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        unawaited(_handleLeave());
      },
      child: Scaffold(
        backgroundColor: MeowoSurface.pageColor(scheme),
        body: SafeArea(
          child: Column(
            children: [
              // Unified 48dp Editor-style top chrome bar
              Container(
                constraints: const BoxConstraints(
                  minHeight: MeowoControl.topBarHeight,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  color: MeowoSurface.chromeColor(scheme),
                  border: Border(
                    bottom: BorderSide(
                      color: MeowoSurface.dividerColor(scheme),
                      width: 0.8,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).backButtonTooltip,
                      constraints: MeowoControl.toolbarIconConstraints,
                      icon: const Icon(
                        Icons.arrow_back,
                        size: MeowoIconSize.md,
                      ),
                      onPressed: () => unawaited(_handleLeave()),
                    ),
                    const SizedBox(width: 2),
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              l10n.memoDetailTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                          if (_saving) ...[
                            const SizedBox(width: 8),
                            Text(
                              l10n.memoSaving,
                              style: MeowoType.captionStyle(
                                scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (!showCompactSwitch)
                      SizedBox(
                        width: 118,
                        child: MeowoSegmentedControl<bool>(
                          height: 32,
                          value: _previewMode,
                          onChanged: (next) {
                            if (next) _saveSync();
                            setState(() => _previewMode = next);
                          },
                          segments: [
                            MeowoSegment(
                              value: false,
                              label: l10n.memoEditMode,
                            ),
                            MeowoSegment(
                              value: true,
                              label: l10n.memoPreviewMode,
                            ),
                          ],
                        ),
                      )
                    else
                      IconButton(
                        constraints: MeowoControl.toolbarIconConstraints,
                        tooltip: _previewMode
                            ? l10n.memoEditMode
                            : l10n.memoPreviewMode,
                        icon: MeowoIconSwap(
                          child: Icon(
                            _previewMode
                                ? Icons.edit_outlined
                                : Icons.visibility_outlined,
                            key: ValueKey(_previewMode),
                            size: MeowoIconSize.md,
                          ),
                        ),
                        onPressed: () {
                          if (!_previewMode) _saveSync();
                          setState(() => _previewMode = !_previewMode);
                        },
                      ),
                    if (!_readOnly)
                      IconButton(
                        constraints: MeowoControl.toolbarIconConstraints,
                        tooltip: memo.pinned ? l10n.memoUnpin : l10n.memoPin,
                        icon: MeowoIconSwap(
                          child: Icon(
                            memo.pinned
                                ? Icons.push_pin
                                : Icons.push_pin_outlined,
                            key: ValueKey(memo.pinned),
                            size: MeowoIconSize.md,
                            color: memo.pinned ? scheme.primary : null,
                          ),
                        ),
                        onPressed: () {
                          if (!_saveSync()) return;
                          unawaited(HapticFeedback.selectionClick());
                          final updated = memoController.togglePinned(memo);
                          setState(() => _memo = updated);
                        },
                      ),
                    MeowoAnchoredMenuButton<String>(
                      tooltip: l10n.more,
                      icon: const Icon(
                        Icons.more_vert,
                        size: MeowoIconSize.md,
                      ),
                      iconConstraints: MeowoControl.toolbarIconConstraints,
                      onSelected: (v) {
                        switch (v) {
                          case 'copy':
                            final combined = _detail.text.trim().isNotEmpty
                                ? '${_basic.text}\n\n---\n\n${_detail.text}'
                                : _basic.text;
                            unawaited(
                              Clipboard.setData(ClipboardData(text: combined)),
                            );
                            ScaffoldMessenger.of(context)
                              ..hideCurrentSnackBar()
                              ..showSnackBar(
                                SnackBar(content: Text(l10n.copied)),
                              );
                          case 'exportMd':
                            unawaited(_exportMarkdown());
                          case 'todo':
                            if (_saveSync()) {
                              final current = _memo;
                              if (current != null) {
                                try {
                                  widget.workspace.todoController
                                      .createTaskFromMemo(
                                        current,
                                        fallbackTitle: l10n.navMemo,
                                      );
                                  ScaffoldMessenger.of(context)
                                    ..hideCurrentSnackBar()
                                    ..showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          l10n.memoCreatedTodoNotice,
                                        ),
                                      ),
                                    );
                                } catch (error) {
                                  ScaffoldMessenger.of(context)
                                    ..hideCurrentSnackBar()
                                    ..showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          describeError(l10n, error),
                                        ),
                                      ),
                                    );
                                }
                              }
                            }
                          case 'promote':
                            unawaited(_promoteToNote());
                          case 'delete':
                            unawaited(_deleteMemo());
                        }
                      },
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: 'copy',
                          child: MeowoMenuRow(
                            icon: Icons.copy_all_outlined,
                            label: l10n.memoCopyMarkdown,
                          ),
                        ),
                        PopupMenuItem(
                          value: 'exportMd',
                          child: MeowoMenuRow(
                            icon: Icons.description_outlined,
                            label: l10n.exportMarkdown,
                          ),
                        ),
                        if (!_readOnly) ...[
                          PopupMenuItem(
                            value: 'todo',
                            child: MeowoMenuRow(
                              icon: Icons.add_task_rounded,
                              label: l10n.memoCreateTodo,
                            ),
                          ),
                          PopupMenuItem(
                            value: 'promote',
                            child: MeowoMenuRow(
                              icon: Icons.note_add_outlined,
                              label: l10n.memoPromoteToNote,
                            ),
                          ),
                          const PopupMenuDivider(),
                          PopupMenuItem(
                            value: 'delete',
                            child: MeowoMenuRow(
                              icon: Icons.delete_outline,
                              label: l10n.memoDelete,
                              destructive: true,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Builder(
                  builder: (context) {
                    final hPad = math.max(
                      14.0,
                      (MediaQuery.sizeOf(context).width - 760) * 0.5,
                    );
                    return ListView(
                      padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 28),
                  children: [
                    if (memo.sourceRef != null) ...[
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: SourceRefChip(
                          sourceRef: memo.sourceRef!,
                          onTap: () async {
                            if (!_saveSync()) return;
                            final navigator = Navigator.of(context);
                            final messenger = ScaffoldMessenger.of(context);
                            final failText = l10n.sourceLinkOpenFailed;
                            final ok = await widget.workspace.openSourceRef(
                              memo.sourceRef!,
                            );
                            if (!mounted) return;
                            if (ok) {
                              navigator.pop();
                            } else {
                              messenger
                                ..hideCurrentSnackBar()
                                ..showSnackBar(
                                  SnackBar(content: Text(failText)),
                                );
                            }
                          },
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    // Section 1: Compact original chat bubble header card
                    Container(
                      padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
                      decoration: BoxDecoration(
                        color: MeowoSurface.blockColor(scheme),
                        borderRadius: BorderRadius.circular(MeowoRadius.md),
                        border: MeowoSurface.hairlineBorder(context),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildSectionHeader(
                            context,
                            icon: Icons.chat_bubble_outline_rounded,
                            title: l10n.memoBasicSection,
                            isDetail: false,
                          ),
                          const SizedBox(height: 6),
                          MeowoFadeThrough(
                            duration: MeowoMotion.enterFast,
                            child: KeyedSubtree(
                              key: ValueKey(_previewMode || _readOnly),
                              child: (_previewMode || _readOnly)
                                  ? MeowoRichMarkdownView(
                                      data: _basic.text.trim().isEmpty
                                          ? '—'
                                          : _basic.text,
                                      selectable: true,
                                      styleSheet: previewSheet,
                                      onWikiLinkTap: (target) {
                                        if (!_saveSync()) return;
                                        unawaited(
                                          openOrCreateWikiLink(
                                            context,
                                            widget.workspace,
                                            target,
                                          ),
                                        );
                                      },
                                      onMarkdownChanged: _readOnly
                                          ? null
                                          : (next) {
                                              _basic.text = next;
                                              _scheduleSave();
                                              setState(() {});
                                            },
                                    )
                                  : TextField(
                                      key: const ValueKey(
                                        'memo-detail-basic-input',
                                      ),
                                      controller: _basic,
                                      focusNode: _basicFocus,
                                      minLines: 1,
                                      maxLines: 6,
                                      onChanged: (_) => _scheduleSave(),
                                      style: MeowoType.bodyStyle(
                                        scheme.onSurface,
                                      ).copyWith(height: 1.48),
                                      decoration: InputDecoration(
                                        hintText: l10n.memoBasicHint,
                                        hintStyle: MeowoType.bodyStyle(
                                          scheme.onSurfaceVariant,
                                        ),
                                        border: InputBorder.none,
                                        enabledBorder: InputBorder.none,
                                        focusedBorder: InputBorder.none,
                                        filled: false,
                                        isDense: true,
                                        contentPadding: EdgeInsets.zero,
                                      ),
                                    ),
                            ),
                          ),
                          _buildAssetAttachments(
                            context,
                            documentId: memo.documentId,
                            assets: memo.basicAssets,
                            isDetail: false,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    // Section 2: Spacious single-page Note paper surface
                    Container(
                      padding: const EdgeInsets.fromLTRB(14, 10, 10, 18),
                      constraints: const BoxConstraints(minHeight: 280),
                      decoration: BoxDecoration(
                        color: MeowoSurface.cardColor(scheme),
                        borderRadius: BorderRadius.circular(MeowoRadius.md),
                        border: MeowoSurface.hairlineBorder(context),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildSectionHeader(
                            context,
                            icon: Icons.article_outlined,
                            title: l10n.memoDetailSection,
                            isDetail: true,
                          ),
                          const SizedBox(height: 8),
                          MeowoFadeThrough(
                            duration: MeowoMotion.enterFast,
                            child: KeyedSubtree(
                              key: ValueKey(_previewMode || _readOnly),
                              child: (_previewMode || _readOnly)
                                  ? MeowoRichMarkdownView(
                                      data: _detail.text.trim().isEmpty
                                          ? '—'
                                          : _detail.text,
                                      selectable: true,
                                      styleSheet: previewSheet,
                                      onWikiLinkTap: (target) {
                                        if (!_saveSync()) return;
                                        unawaited(
                                          openOrCreateWikiLink(
                                            context,
                                            widget.workspace,
                                            target,
                                          ),
                                        );
                                      },
                                      onMarkdownChanged: _readOnly
                                          ? null
                                          : (next) {
                                              _detail.text = next;
                                              _scheduleSave();
                                              setState(() {});
                                            },
                                    )
                                  : TextField(
                                      key: const ValueKey(
                                        'memo-detail-body-input',
                                      ),
                                      controller: _detail,
                                      focusNode: _detailFocus,
                                      minLines: 10,
                                      maxLines: null,
                                      onChanged: (_) => _scheduleSave(),
                                      style: MeowoType.bodyStyle(
                                        scheme.onSurface,
                                      ).copyWith(height: 1.55),
                                      decoration: InputDecoration(
                                        hintText: l10n.memoDetailHint,
                                        hintStyle: MeowoType.bodyStyle(
                                          scheme.onSurfaceVariant,
                                        ),
                                        border: InputBorder.none,
                                        enabledBorder: InputBorder.none,
                                        focusedBorder: InputBorder.none,
                                        filled: false,
                                        isDense: true,
                                        contentPadding: EdgeInsets.zero,
                                      ),
                                    ),
                            ),
                          ),
                          _buildAssetAttachments(
                            context,
                            documentId: memo.documentId,
                            assets: memo.detailAssets,
                            isDetail: true,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    ListenableBuilder(
                      listenable: _textStatsListenable,
                      builder: (context, _) {
                        final stats = _currentStats();
                        if (stats.words == 0) return const SizedBox.shrink();
                        return Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Text(
                            key: const ValueKey('memo-stats-footer'),
                            l10n.markdownStatsSummary(
                              stats.words,
                              stats.readingMinutes,
                            ),
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        );
                      },
                    ),
                    ],
                  );
                  },
                ),
              ),
              MeowoReveal(
                visible: !_previewMode && !_readOnly,
                slideOffset: const Offset(0, 0.25),
                alignment: Alignment.bottomCenter,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
                      child: WikiLinkSuggestionBar(
                        controller: _activeEditor,
                        documents: widget.workspace.allActiveDocuments,
                        onInserted: () {
                          _scheduleSave();
                          (_activeEditor == _basic
                                  ? _basicFocus
                                  : _detailFocus)
                              .requestFocus();
                        },
                      ),
                    ),
                    MeowoReveal(
                      visible: _showMathBar,
                      slideOffset: const Offset(0, 0.14),
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                        child: MathComposerBar(
                          controller: _activeEditor,
                          onInserted: () {
                            _scheduleSave();
                            (_activeEditor == _basic
                                    ? _basicFocus
                                    : _detailFocus)
                                .requestFocus();
                          },
                        ),
                      ),
                    ),
                    _buildBottomFormatToolbar(context),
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
