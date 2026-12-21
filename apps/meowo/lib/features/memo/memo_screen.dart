import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../platform/export_target.dart';
import '../../ui/anchored_menu.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import 'memo_controller.dart';
import 'memo_detail_screen.dart';

class MemoScreen extends StatefulWidget {
  const MemoScreen({
    super.key,
    required this.workspace,
    this.topTabsBar,
  });

  final WorkspaceController workspace;
  final Widget? topTabsBar;

  @override
  State<MemoScreen> createState() => _MemoScreenState();
}

class _MemoScreenState extends State<MemoScreen> {
  final TextEditingController _composer = TextEditingController();
  final FocusNode _composerFocus = FocusNode();
  final TextEditingController _search = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<StagedMemoAttachment> _staged = [];
  bool _searching = false;
  bool _showFormatBar = false;
  bool _didInitialScroll = false;

  MemoController get memoController => widget.workspace.memoController;

  @override
  void initState() {
    super.initState();
    if (!memoController.initialized) {
      memoController.refresh();
    }
    _search.text = memoController.query;
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom(jump: true));
  }

  @override
  void didUpdateWidget(covariant MemoScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspace != widget.workspace) {
      if (!memoController.initialized) memoController.refresh();
      _search.text = memoController.query;
      _didInitialScroll = false;
    }
  }

  @override
  void dispose() {
    for (final s in _staged) {
      unawaited(discardPickedFile(s.picked));
    }
    _staged.clear();
    _composer.dispose();
    _composerFocus.dispose();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToBottom({bool jump = false}) {
    if (!mounted || !_scroll.hasClients) return;
    final target = _scroll.position.maxScrollExtent;
    if (jump || MeowoMotion.reduce(context)) {
      _scroll.jumpTo(target);
    } else {
      unawaited(
        _scroll.animateTo(
          target,
          duration: MeowoMotion.enterMedium,
          curve: MeowoMotion.standard,
        ),
      );
    }
  }

  Future<void> _guard(FutureOr<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      final msg = describeError(context.l10n, error);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<void> _pickAttachment({required bool imageOnly}) async {
    if (memoController.readOnly) return;
    await _guard(() async {
      final picked = await pickFileForImport(
        mimeTypes: imageOnly
            ? const ['image/png', 'image/jpeg', 'image/webp', 'image/gif']
            : null,
        extensions: imageOnly
            ? const ['png', 'jpg', 'jpeg', 'webp', 'gif']
            : null,
      );
      if (picked == null) return;
      if (!mounted) {
        await discardPickedFile(picked);
        return;
      }
      final isImg = imageOnly || picked.mime.startsWith('image/');
      setState(() {
        _staged.add(StagedMemoAttachment(picked: picked, isImage: isImg));
      });
    });
  }

  void _removeStaged(int index) {
    final removed = _staged.removeAt(index);
    unawaited(discardPickedFile(removed.picked));
    setState(() {});
  }

  Future<void> _send() async {
    if (memoController.readOnly || memoController.sending) return;
    final text = _composer.text.trim();
    if (text.isEmpty && _staged.isEmpty) return;
    final toSend = List<StagedMemoAttachment>.of(_staged);
    await _guard(() async {
      await memoController.sendMemo(
        basicMarkdown: text,
        attachments: toSend,
      );
      // Only discard picked temp files AFTER sendMemo succeeds so a failed
      // send keeps staged files intact on disk for retry.
      for (final item in toSend) {
        await discardPickedFile(item.picked);
      }
      if (!mounted) return;
      _composer.clear();
      setState(() {
        _staged.clear();
      });
      unawaited(HapticFeedback.lightImpact());
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _scrollToBottom(jump: false),
      );
    });
  }

  void _wrapComposer(String prefix, String suffix, String placeholder) {
    final value = _composer.value;
    final text = value.text;
    final sel = value.selection;
    final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final end = sel.isValid ? sel.end.clamp(start, text.length) : text.length;
    final selected = text.substring(start, end);
    final inner = selected.isEmpty ? placeholder : selected;
    final nextText =
        '${text.substring(0, start)}$prefix$inner$suffix${text.substring(end)}';
    _composer.value = TextEditingValue(
      text: nextText,
      selection: TextSelection(
        baseOffset: start + prefix.length,
        extentOffset: start + prefix.length + inner.length,
      ),
    );
    _composerFocus.requestFocus();
    setState(() {});
  }

  void _prefixComposerLine(String prefix) {
    final value = _composer.value;
    final text = value.text;
    final sel = value.selection;
    final cursor = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final lineStart =
        cursor == 0 ? 0 : (text.lastIndexOf('\n', cursor - 1) + 1);
    final nextText =
        '${text.substring(0, lineStart)}$prefix${text.substring(lineStart)}';
    _composer.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: cursor + prefix.length),
    );
    _composerFocus.requestFocus();
    setState(() {});
  }

  Future<void> _openDetail(MemoItemModel memo) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => MemoDetailScreen(
          workspace: widget.workspace,
          memoId: memo.id,
        ),
      ),
    );
  }

  Future<void> _confirmDeleteMemo(MemoItemModel memo) async {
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
    await _guard(() async {
      final openTab = widget.workspace.tabs
          .where((t) => t.documentId == memo.documentId)
          .firstOrNull;
      if (openTab != null) {
        await widget.workspace.closeTab(openTab);
      }
      memoController.deleteMemo(memo.id);
    });
  }

  Future<void> _promoteMemo(MemoItemModel memo) async {
    final l10n = context.l10n;
    await _guard(() async {
      memoController.promoteMemoToNote(memo.id);
      await widget.workspace.refresh(reloadReadingProgress: false, silent: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.memoPromotedSuccess)));
    });
  }

  String _dayHeaderLabel(BuildContext context, int epochMs) {
    final l10n = context.l10n;
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    final now = DateTime.now();
    final dayKey = formatIsoDate(dt);
    final todayKey = formatIsoDate(now);
    final yesterdayKey = formatIsoDate(DateTime(now.year, now.month, now.day - 1));
    if (dayKey == todayKey) return l10n.memoToday;
    if (dayKey == yesterdayKey) return l10n.memoYesterday;
    return dayKey;
  }

  String _timeLabel(int epochMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  Widget _buildComposer(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      decoration: BoxDecoration(
        color: MeowoSurface.cardColor(scheme),
        border: Border(
          top: BorderSide(color: MeowoSurface.dividerColor(scheme), width: 0.8),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_staged.isNotEmpty)
            SizedBox(
              height: 66,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.only(bottom: 8),
                itemCount: _staged.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final item = _staged[index];
                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      if (item.isImage)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.file(
                            File(item.path),
                            width: 58,
                            height: 58,
                            fit: BoxFit.cover,
                            cacheWidth: 160,
                            errorBuilder: (_, _, _) => Container(
                              width: 58,
                              height: 58,
                              color: MeowoSurface.blockColor(scheme),
                              child: const Icon(Icons.image_outlined, size: 22),
                            ),
                          ),
                        )
                      else
                        Container(
                          height: 58,
                          constraints: const BoxConstraints(maxWidth: 160),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: MeowoSurface.blockColor(scheme),
                            borderRadius: BorderRadius.circular(10),
                            border: MeowoSurface.hairlineBorder(context),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.attach_file, size: 16),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  item.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                        ),
                      Positioned(
                        right: -6,
                        top: -6,
                        child: GestureDetector(
                          onTap: () => _removeStaged(index),
                          child: Container(
                            width: 20,
                            height: 20,
                            decoration: BoxDecoration(
                              color: scheme.inverseSurface,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.close,
                              size: 13,
                              color: scheme.onInverseSurface,
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          if (_showFormatBar && !memoController.readOnly)
            SizedBox(
              height: 34,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.only(bottom: 6),
                children: [
                  _MiniMdChip('H1', () => _prefixComposerLine('# ')),
                  _MiniMdChip('B', () => _wrapComposer('**', '**', 'bold')),
                  _MiniMdChip('I', () => _wrapComposer('*', '*', 'italic')),
                  _MiniMdChip('</>', () => _wrapComposer('`', '`', 'code')),
                  _MiniMdChip('>', () => _prefixComposerLine('> ')),
                  _MiniMdChip('•', () => _prefixComposerLine('- ')),
                  _MiniMdChip.icon(
                    icon: Icons.check_box_outlined,
                    onTap: () => _prefixComposerLine('- [ ] '),
                  ),
                ],
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (!memoController.readOnly) ...[
                IconButton(
                  key: const ValueKey('memo-composer-image-btn'),
                  tooltip: l10n.memoAddImage,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _pickAttachment(imageOnly: true),
                  icon: const Icon(Icons.image_outlined, size: 21),
                ),
                IconButton(
                  key: const ValueKey('memo-composer-file-btn'),
                  tooltip: l10n.memoAddAttachment,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _pickAttachment(imageOnly: false),
                  icon: const Icon(Icons.attach_file, size: 21),
                ),
                IconButton(
                  key: const ValueKey('memo-composer-md-toggle'),
                  tooltip: l10n.memoMarkdownBar,
                  visualDensity: VisualDensity.compact,
                  onPressed: () =>
                      setState(() => _showFormatBar = !_showFormatBar),
                  icon: Icon(
                    Icons.text_format,
                    size: 21,
                    color: _showFormatBar ? scheme.primary : null,
                  ),
                ),
              ],
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: MeowoSurface.blockColor(scheme),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: TextField(
                    key: const ValueKey('memo-composer-input'),
                    controller: _composer,
                    focusNode: _composerFocus,
                    enabled: !memoController.readOnly,
                    minLines: 1,
                    maxLines: 5,
                    keyboardType: TextInputType.multiline,
                    decoration: InputDecoration(
                      hintText: l10n.memoComposerHint,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _composer,
                builder: (context, value, _) {
                  final canSend =
                      !memoController.readOnly &&
                      !memoController.sending &&
                      (value.text.trim().isNotEmpty || _staged.isNotEmpty);
                  return FilledButton(
                    key: const ValueKey('memo-composer-send'),
                    onPressed: canSend ? _send : null,
                    style: FilledButton.styleFrom(
                      shape: const CircleBorder(),
                      minimumSize: const Size(42, 42),
                      padding: EdgeInsets.zero,
                    ),
                    child: memoController.sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.arrow_upward_rounded, size: 21),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 760;

    return ListenableBuilder(
      listenable: memoController,
      builder: (context, _) {
        final memos = memoController.memos;
        if (!_didInitialScroll && memos.isNotEmpty) {
          _didInitialScroll = true;
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _scrollToBottom(jump: true),
          );
        }

        return ColoredBox(
          color: MeowoSurface.pageColor(scheme),
          child: Column(
            children: [
              if (widget.topTabsBar != null) widget.topTabsBar!,
              Padding(
                padding: EdgeInsets.fromLTRB(wide ? 24 : 16, 12, wide ? 20 : 12, 8),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(
                        Icons.chat_bubble_outline_rounded,
                        color: scheme.onPrimaryContainer,
                        size: 19,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.memoTitle,
                            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (memoController.total > 0)
                            Text(
                              '${memoController.total}',
                              style: MeowoType.captionStyle(
                                scheme.onSurfaceVariant,
                                tabularFigures: true,
                              ),
                            ),
                        ],
                      ),
                    ),
                    FilterChip(
                      key: const ValueKey('memo-pinned-filter'),
                      selected: memoController.pinnedOnly,
                      showCheckmark: false,
                      avatar: Icon(
                        memoController.pinnedOnly
                            ? Icons.push_pin
                            : Icons.push_pin_outlined,
                        size: 15,
                      ),
                      label: Text(l10n.memoPinnedOnly),
                      onSelected: (_) => memoController.togglePinnedOnly(),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      key: const ValueKey('memo-search-toggle'),
                      tooltip: l10n.memoSearchHint,
                      icon: Icon(_searching ? Icons.close : Icons.search),
                      onPressed: () {
                        setState(() {
                          _searching = !_searching;
                          if (!_searching) {
                            _search.clear();
                            memoController.setQuery('');
                          }
                        });
                      },
                    ),
                  ],
                ),
              ),
              if (_searching)
                Padding(
                  padding: EdgeInsets.fromLTRB(wide ? 24 : 14, 0, wide ? 24 : 14, 8),
                  child: TextField(
                    key: const ValueKey('memo-search-input'),
                    controller: _search,
                    autofocus: true,
                    onChanged: memoController.setQuery,
                    decoration: InputDecoration(
                      hintText: l10n.memoSearchHint,
                      prefixIcon: const Icon(Icons.search, size: 19),
                      isDense: true,
                    ),
                  ),
                ),
              Expanded(
                child: memos.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(32),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.forum_outlined,
                                size: 54,
                                color: scheme.outline,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                l10n.memoEmptyTitle,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 6),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 320),
                                child: Text(
                                  l10n.memoEmptyBody,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: scheme.onSurfaceVariant),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.builder(
                        controller: _scroll,
                        padding: EdgeInsets.fromLTRB(
                          wide ? 28 : 12,
                          8,
                          wide ? 28 : 12,
                          16,
                        ),
                        itemCount: memos.length,
                        itemBuilder: (context, index) {
                          final memo = memos[index];
                          final prevDay = index == 0
                              ? null
                              : formatIsoDate(
                                  DateTime.fromMillisecondsSinceEpoch(
                                    memos[index - 1].createdAt,
                                  ),
                                );
                          final curDay = formatIsoDate(
                            DateTime.fromMillisecondsSinceEpoch(memo.createdAt),
                          );
                          final showDateHeader = prevDay != curDay;
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (showDateHeader)
                                Center(
                                  child: Container(
                                    margin: const EdgeInsets.symmetric(vertical: 10),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: MeowoSurface.blockColor(scheme),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      _dayHeaderLabel(context, memo.createdAt),
                                      style: MeowoType.captionStyle(
                                        scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ),
                              _MemoBubbleCard(
                                key: ValueKey('memo-bubble-${memo.id}'),
                                memo: memo,
                                controller: memoController,
                                timeLabel: _timeLabel(memo.createdAt),
                                readOnly: memoController.readOnly,
                                onTap: () => _openDetail(memo),
                                onTogglePin: () => _guard(
                                  () => memoController.togglePinned(memo),
                                ),
                                onCopyMarkdown: () async {
                                  final combined = memo.hasDetail
                                      ? '${memo.basicMarkdown}\n\n---\n\n${memo.detailMarkdown}'
                                      : memo.basicMarkdown;
                                  await Clipboard.setData(
                                    ClipboardData(text: combined),
                                  );
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context)
                                    ..hideCurrentSnackBar()
                                    ..showSnackBar(
                                      SnackBar(content: Text(l10n.copied)),
                                    );
                                },
                                onOpenCanvas: () => _guard(
                                  () => widget.workspace
                                      .openDocument(memo.documentId),
                                ),
                                onPromoteToNote: () => _promoteMemo(memo),
                                onDelete: () => _confirmDeleteMemo(memo),
                              ),
                            ],
                          );
                        },
                      ),
              ),
              _buildComposer(context),
            ],
          ),
        );
      },
    );
  }
}

class _MiniMdChip extends StatelessWidget {
  const _MiniMdChip(this.label, this.onTap) : icon = null;
  const _MiniMdChip.icon({required IconData this.icon, required this.onTap})
    : label = null;

  final String? label;
  final IconData? icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 6),
      child: Material(
        color: MeowoSurface.blockColor(scheme),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Center(
              child: icon != null
                  ? Icon(icon, size: 15, color: scheme.onSurface)
                  : Text(
                      label!,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MemoBubbleCard extends StatelessWidget {
  const _MemoBubbleCard({
    super.key,
    required this.memo,
    required this.controller,
    required this.timeLabel,
    required this.readOnly,
    required this.onTap,
    required this.onTogglePin,
    required this.onCopyMarkdown,
    required this.onOpenCanvas,
    required this.onPromoteToNote,
    required this.onDelete,
  });

  final MemoItemModel memo;
  final MemoController controller;
  final String timeLabel;
  final bool readOnly;
  final VoidCallback onTap;
  final VoidCallback onTogglePin;
  final VoidCallback onCopyMarkdown;
  final VoidCallback onOpenCanvas;
  final VoidCallback onPromoteToNote;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final isLight = scheme.brightness == Brightness.light;
    final maxBubbleW = (MediaQuery.sizeOf(context).width * 0.84).clamp(240.0, 560.0);
    final bubbleColor = isLight
        ? Color.alphaBlend(
            scheme.primaryContainer.withValues(alpha: 0.42),
            MeowoSurface.cardColor(scheme),
          )
        : Color.alphaBlend(
            scheme.primaryContainer.withValues(alpha: 0.28),
            MeowoSurface.cardColor(scheme),
          );

    final basicImages = memo.basicImages;
    final basicFiles = memo.basicFiles;

    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxBubbleW),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Material(
            color: bubbleColor,
            shape: RoundedRectangleBorder(
              borderRadius: const BorderRadiusDirectional.only(
                topStart: Radius.circular(18),
                topEnd: Radius.circular(18),
                bottomStart: Radius.circular(18),
                bottomEnd: Radius.circular(6),
              ),
              side: BorderSide(
                color: memo.pinned
                    ? scheme.primary.withValues(alpha: 0.45)
                    : MeowoSurface.dividerColor(scheme),
                width: memo.pinned ? 1.2 : 0.75,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (memo.basicMarkdown.trim().isNotEmpty)
                      MarkdownBody(
                        data: memo.basicMarkdown,
                        shrinkWrap: true,
                        softLineBreak: true,
                        styleSheet: MarkdownStyleSheet.fromTheme(
                          Theme.of(context),
                        ).copyWith(
                          p: TextStyle(
                            fontSize: 14.5,
                            height: 1.45,
                            color: scheme.onSurface,
                          ),
                          codeblockDecoration: BoxDecoration(
                            color: MeowoSurface.blockColor(scheme),
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    if (basicImages.isNotEmpty) ...[
                      if (memo.basicMarkdown.trim().isNotEmpty)
                        const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final img in basicImages)
                            MemoImageThumbTile(
                              documentId: memo.documentId,
                              asset: img,
                              controller: controller,
                              size: basicImages.length == 1 ? 190 : 96,
                            ),
                        ],
                      ),
                    ],
                    if (basicFiles.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final file in basicFiles)
                            ActionChip(
                              visualDensity: VisualDensity.compact,
                              avatar: const Icon(Icons.attach_file, size: 15),
                              label: Text(
                                file.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12),
                              ),
                              onPressed: () async {
                                try {
                                  await controller.openMemoAsset(
                                    memo.documentId,
                                    file,
                                  );
                                } catch (error) {
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context)
                                    ..hideCurrentSnackBar()
                                    ..showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          describeError(context.l10n, error),
                                        ),
                                      ),
                                    );
                                }
                              },
                            ),
                        ],
                      ),
                    ],
                    if (memo.hasDetail) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: MeowoSurface.cardColor(scheme)
                              .withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.article_outlined,
                              size: 14,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                _detailSummary(l10n, memo),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.primary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.chevron_right,
                              size: 15,
                              color: scheme.primary,
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (memo.pinned) ...[
                          Icon(Icons.push_pin, size: 12, color: scheme.primary),
                          const SizedBox(width: 4),
                        ],
                        Text(
                          timeLabel,
                          style: MeowoType.captionStyle(
                            scheme.onSurfaceVariant,
                            tabularFigures: true,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            l10n.memoTapToEditDetail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeowoType.captionStyle(
                              scheme.onSurfaceVariant.withValues(alpha: 0.75),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        MeowoAnchoredMenuButton<String>(
                          icon: Icon(
                            Icons.more_horiz,
                            size: 16,
                            color: scheme.onSurfaceVariant,
                          ),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          iconConstraints: const BoxConstraints(
                            minWidth: 26,
                            minHeight: 24,
                          ),
                          onSelected: (v) {
                            switch (v) {
                              case 'detail':
                                onTap();
                              case 'pin':
                                onTogglePin();
                              case 'copy':
                                onCopyMarkdown();
                              case 'canvas':
                                onOpenCanvas();
                              case 'promote':
                                onPromoteToNote();
                              case 'delete':
                                onDelete();
                            }
                          },
                          itemBuilder: (context) => [
                            PopupMenuItem(
                              value: 'detail',
                              child: Text(l10n.memoDetailTitle),
                            ),
                            if (!readOnly)
                              PopupMenuItem(
                                value: 'pin',
                                child: Text(
                                  memo.pinned ? l10n.memoUnpin : l10n.memoPin,
                                ),
                              ),
                            PopupMenuItem(
                              value: 'copy',
                              child: Text(l10n.memoCopyMarkdown),
                            ),
                            PopupMenuItem(
                              value: 'canvas',
                              child: Text(l10n.memoOpenCanvas),
                            ),
                            if (!readOnly) ...[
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
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _detailSummary(AppLocalizations l10n, MemoItemModel memo) {
    final parts = <String>[l10n.memoHasDetail];
    if (memo.detailImages.isNotEmpty) {
      parts.add(l10n.memoImagesCount(memo.detailImages.length));
    }
    if (memo.detailFiles.isNotEmpty) {
      parts.add(l10n.memoFilesCount(memo.detailFiles.length));
    }
    return parts.join(' · ');
  }
}

class MemoImageThumbTile extends StatelessWidget {
  const MemoImageThumbTile({
    super.key,
    required this.documentId,
    required this.asset,
    required this.controller,
    this.size = 110,
    this.onRemove,
  });

  final String documentId;
  final MemoAssetRef asset;
  final MemoController controller;
  final double size;
  final VoidCallback? onRemove;

  Future<void> _openFullScreen(BuildContext context) async {
    try {
      final path = await controller.extractMemoAssetToTemp(documentId, asset);
      if (!context.mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(
              backgroundColor: Colors.black,
              foregroundColor: Colors.white,
              title: Text(asset.name),
            ),
            body: Center(
              child: InteractiveViewer(
                minScale: 0.5,
                maxScale: 5.0,
                child: Image.file(
                  File(path),
                  cacheWidth: 2048,
                  errorBuilder: (_, _, _) => const Icon(
                    Icons.broken_image_outlined,
                    color: Colors.white70,
                    size: 48,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(describeError(context.l10n, error))),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final img = controller.peekImageThumb(documentId, asset.assetId);
    if (img == null) {
      controller.ensureImageThumb(documentId, asset);
    }
    return Stack(
      clipBehavior: Clip.none,
      children: [
        GestureDetector(
          onTap: () => unawaited(_openFullScreen(context)),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: size,
              height: size,
              color: MeowoSurface.blockColor(scheme),
              child: img != null
                  ? RawImage(
                      image: img,
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.medium,
                    )
                  : Center(
                      child: Icon(
                        Icons.image_outlined,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
            ),
          ),
        ),
        if (onRemove != null)
          Positioned(
            right: -6,
            top: -6,
            child: GestureDetector(
              onTap: onRemove,
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: scheme.inverseSurface,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.close,
                  size: 14,
                  color: scheme.onInverseSurface,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
