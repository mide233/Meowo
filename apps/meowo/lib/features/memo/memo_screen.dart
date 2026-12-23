import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../l10n/count_text.dart';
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
import '../../ui/swipe_action_tile.dart';
import '../../ui/tokens.dart';
import '../editor/wiki_link_helper.dart';
import 'memo_controller.dart';
import 'memo_detail_screen.dart';
import 'memo_sketch_sheet.dart';

class MemoScreen extends StatefulWidget {
  const MemoScreen({
    super.key,
    required this.workspace,
    this.topTabsBar,
    this.showPortraitChrome = true,
    this.showWideSidebar = true,
    this.topContentInset = 0.0,
    this.topHeaderCollapseOffset,
    this.bottomContentInset = 0.0,
  });

  final WorkspaceController workspace;
  final Widget? topTabsBar;
  final bool showPortraitChrome;
  final bool showWideSidebar;
  final double topContentInset;
  final ValueListenable<double>? topHeaderCollapseOffset;
  final double bottomContentInset;

  @override
  State<MemoScreen> createState() => MemoScreenState();
}

final ValueNotifier<double> _kZeroHeaderCollapse = ValueNotifier<double>(0.0);

class MemoScreenState extends State<MemoScreen> {
  final TextEditingController _composer = TextEditingController();
  final FocusNode _composerFocus = FocusNode();
  final TextEditingController _search = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<StagedMemoAttachment> _staged = [];
  Timer? _searchDebounce;
  bool _showFormatBar = false;
  bool _didInitialScroll = false;
  bool _selectionMode = false;
  final Set<String> _selectedIds = {};
  final Map<String, GlobalKey> _memoItemKeys = {};
  int _handledFocusGen = 0;
  String? _highlightedMemoId;
  Timer? _highlightTimer;
  double _portraitPinnedHeaderHeight = 46.0;
  double _portraitBottomBarHeight = 104.0;
  double _portraitComposerHeight = 104.0;
  ThemeData? _cachedStyleTheme;
  MarkdownStyleSheet? _cachedBubbleStyleSheet;
  List<MemoItemModel>? _cachedTimelineMemos;
  String? _cachedTimelineDayKey;
  String? _cachedTimelineTodayLabel;
  String? _cachedTimelineYesterdayLabel;
  List<_TimelineEntry> _cachedTimelineEntries = const [];

  MemoController get memoController => widget.workspace.memoController;

  bool handleBack() {
    if (_selectionMode) {
      _exitSelectionMode();
      return true;
    }
    return false;
  }

  GlobalKey _keyForMemo(String id) =>
      _memoItemKeys.putIfAbsent(id, () => GlobalKey(debugLabel: 'memo-$id'));

  @override
  void initState() {
    super.initState();
    if (!memoController.initialized) {
      memoController.refresh();
    }
    _search.text = memoController.query;
    memoController.addListener(_onMemoControllerChanged);
    if (memoController.pendingFocusMemoId != null) {
      _didInitialScroll = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_handlePendingFocus()),
      );
    } else {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _scrollToBottom(jump: true),
      );
    }
  }

  @override
  void didUpdateWidget(covariant MemoScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspace != widget.workspace) {
      oldWidget.workspace.memoController.removeListener(
        _onMemoControllerChanged,
      );
      if (!memoController.initialized) memoController.refresh();
      _search.text = memoController.query;
      _didInitialScroll = false;
      _selectionMode = false;
      _selectedIds.clear();
      _handledFocusGen = 0;
      memoController.addListener(_onMemoControllerChanged);
      if (memoController.pendingFocusMemoId != null) {
        _didInitialScroll = true;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => unawaited(_handlePendingFocus()),
        );
      }
    }
  }

  void _onMemoControllerChanged() {
    if (!mounted) return;
    if (memoController.pendingFocusMemoId != null &&
        memoController.focusGeneration != _handledFocusGen) {
      unawaited(_handlePendingFocus());
    }
  }

  Future<void> _handlePendingFocus() async {
    if (!mounted) return;
    final targetId = memoController.consumePendingFocusMemoId();
    if (targetId == null || targetId.isEmpty) return;
    _handledFocusGen = memoController.focusGeneration;
    _didInitialScroll = true;
    final found = await memoController.revealMemo(targetId);
    if (!mounted) return;
    if (_search.text != memoController.query) {
      _search.text = memoController.query;
    }
    if (!found) return;
    _highlightTimer?.cancel();
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
      _highlightedMemoId = targetId;
    });
    _highlightTimer = Timer(const Duration(milliseconds: 2400), () {
      if (mounted && _highlightedMemoId == targetId) {
        setState(() => _highlightedMemoId = null);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToMemo(targetId),
    );
  }

  void _scrollToMemo(String memoId, {int attempt = 0}) {
    if (!mounted) return;
    final itemCtx = _memoItemKeys[memoId]?.currentContext;
    if (itemCtx != null) {
      unawaited(
        Scrollable.ensureVisible(
          itemCtx,
          alignment: 0.35,
          duration: MeowoMotion.reduce(context)
              ? Duration.zero
              : MeowoMotion.enterMedium,
          curve: MeowoMotion.standard,
        ),
      );
      return;
    }
    if (!_scroll.hasClients || attempt >= 5) return;
    final entries = _timelineEntriesFor(context.l10n, memoController.memos);
    final idx = entries.indexWhere((e) => e.memo?.id == memoId);
    if (idx < 0 || entries.isEmpty) return;
    final total = entries.length + (memoController.hasMore ? 1 : 0);
    final fraction =
        ((idx + (memoController.hasMore ? 1 : 0)) / math.max(1, total - 1))
            .clamp(0.0, 1.0);
    final maxExtent = _scroll.position.maxScrollExtent;
    _scroll.jumpTo((fraction * maxExtent).clamp(0.0, maxExtent));
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToMemo(memoId, attempt: attempt + 1),
    );
  }

  @override
  void dispose() {
    memoController.removeListener(_onMemoControllerChanged);
    _highlightTimer?.cancel();
    _searchDebounce?.cancel();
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

  Future<void> _openSketchPad() async {
    if (memoController.readOnly) return;
    await _guard(() async {
      final picked = await showMemoSketchSheet(context);
      if (picked == null) return;
      if (!mounted) {
        await discardPickedFile(picked);
        return;
      }
      setState(() {
        _staged.add(StagedMemoAttachment(picked: picked, isImage: true));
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

  void _enterSelectionMode([String? initialId]) {
    if (memoController.readOnly) return;
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _selectionMode = true;
      if (initialId != null) _selectedIds.add(initialId);
    });
  }

  void _exitSelectionMode() {
    if (!_selectionMode && _selectedIds.isEmpty) return;
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
  }

  void _toggleSelectMemo(String id) {
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      if (!_selectedIds.remove(id)) {
        _selectedIds.add(id);
      }
    });
  }

  Future<void> _confirmBatchDeleteMemos(List<MemoItemModel> selected) async {
    if (selected.isEmpty) return;
    final l10n = context.l10n;
    final ok = await showMeowoDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.memoDelete),
        content: Text(l10n.memoDeleteSelectedConfirm(selected.length)),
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
      final docIds = {for (final m in selected) m.documentId};
      final tabsToClose = widget.workspace.tabs
          .where((t) => docIds.contains(t.documentId))
          .toList(growable: false);
      for (final tab in tabsToClose) {
        await widget.workspace.closeTab(tab);
      }
      memoController.batchDelete(selected.map((m) => m.id));
      if (mounted) _exitSelectionMode();
    });
  }

  double _paneHPad(BuildContext context, {required bool wide}) {
    if (!wide) return 14;
    return MediaQuery.sizeOf(context).width < 960 ? 16 : 28;
  }

  Widget _buildSelectionHeaderBar(
    BuildContext context, {
    required List<MemoItemModel> memos,
    required List<MemoItemModel> selectedMemos,
    required bool wide,
  }) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final allSelected =
        memos.isNotEmpty && selectedMemos.length == memos.length;
    final hPad = _paneHPad(context, wide: wide);
    return Padding(
      padding: EdgeInsets.fromLTRB(hPad, 2, hPad, 6),
      child: Container(
        key: const ValueKey('memo-selection-header'),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: scheme.primaryContainer.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(MeowoRadius.md),
          border: Border.all(
            color: scheme.primary.withValues(alpha: 0.35),
            width: 0.85,
          ),
        ),
        child: Row(
          children: [
            IconButton(
              key: const ValueKey('memo-select-close'),
              tooltip: l10n.close,
              visualDensity: VisualDensity.compact,
              onPressed: _exitSelectionMode,
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                l10n.selectedCount(selectedMemos.length),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeowoType.labelStyle(
                  scheme.onSurface,
                  weight: FontWeight.w600,
                  tabularFigures: true,
                ),
              ),
            ),
            TextButton(
              key: const ValueKey('memo-select-all'),
              onPressed: memos.isEmpty
                  ? null
                  : () {
                      setState(() {
                        if (allSelected) {
                          _selectedIds.clear();
                        } else {
                          _selectedIds
                            ..clear()
                            ..addAll(memos.map((m) => m.id));
                        }
                      });
                    },
              child: Text(allSelected ? l10n.clearSelection : l10n.selectAll),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBatchActionBar(
    BuildContext context, {
    required List<MemoItemModel> selectedMemos,
    required bool wide,
    bool floating = false,
  }) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final isLight = scheme.brightness == Brightness.light;
    final hPad = _paneHPad(context, wide: wide);
    final hasSelection = selectedMemos.isNotEmpty;
    final shouldPin = selectedMemos.any((m) => !m.pinned);

    Widget actionBtn({
      required Key key,
      required IconData icon,
      required String label,
      required VoidCallback? onPressed,
      bool destructive = false,
    }) {
      final fg = destructive ? scheme.error : scheme.onSurface;
      return TextButton.icon(
        key: key,
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: fg,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        ),
        icon: Icon(icon, size: MeowoIconSize.sm),
        label: Text(label),
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 8),
      child: Container(
        key: const ValueKey('memo-batch-bar'),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: floating
              ? MeowoSurface.floatingColor(
                  scheme,
                ).withValues(alpha: isLight ? 0.94 : 0.92)
              : MeowoSurface.cardColor(scheme),
          borderRadius: BorderRadius.circular(20),
          border: MeowoSurface.hairlineBorder(context, strong: true),
          boxShadow: MeowoSurface.elevatedShadows(context, floating: floating),
        ),
        child: MeowoHorizontalFade(
          fadeColor: MeowoSurface.cardColor(scheme),
          leadingWidth: 14,
          trailingWidth: 20,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
            children: [
              actionBtn(
                key: const ValueKey('memo-batch-pin'),
                icon: shouldPin ? Icons.push_pin : Icons.push_pin_outlined,
                label: shouldPin ? l10n.memoPin : l10n.memoUnpin,
                onPressed: !hasSelection
                    ? null
                    : () => _guard(() {
                        memoController.batchSetPinned(
                          selectedMemos.map((m) => m.id),
                          shouldPin,
                        );
                        _exitSelectionMode();
                      }),
              ),
              actionBtn(
                key: const ValueKey('memo-batch-copy'),
                icon: Icons.copy_outlined,
                label: l10n.memoCopyMarkdown,
                onPressed: !hasSelection
                    ? null
                    : () {
                        final combined = selectedMemos
                            .map((m) {
                              final detail = m.detailMarkdown.trim();
                              return detail.isNotEmpty
                                  ? '${m.basicMarkdown}\n\n$detail'
                                  : m.basicMarkdown;
                            })
                            .where((s) => s.trim().isNotEmpty)
                            .join('\n\n---\n\n');
                        unawaited(
                          Clipboard.setData(ClipboardData(text: combined)),
                        );
                        ScaffoldMessenger.of(context)
                          ..hideCurrentSnackBar()
                          ..showSnackBar(
                            SnackBar(content: Text(l10n.copied)),
                          );
                        _exitSelectionMode();
                      },
              ),
              actionBtn(
                key: const ValueKey('memo-batch-delete'),
                icon: Icons.delete_outline,
                label: l10n.delete,
                destructive: true,
                onPressed: !hasSelection
                    ? null
                    : () => unawaited(_confirmBatchDeleteMemos(selectedMemos)),
              ),
              ],
            ),
          ),
        ),
      ),
    );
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

  Future<void> _createTodoFromMemo(MemoItemModel memo) async {
    final l10n = context.l10n;
    await _guard(() {
      widget.workspace.todoController.createTaskFromMemo(
        memo,
        fallbackTitle: l10n.navMemo,
      );
      if (!mounted) return;
      unawaited(HapticFeedback.lightImpact());
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.memoCreatedTodoNotice)));
    });
  }

  Future<void> _openSourceRef(SourceRef ref) async {
    final ok = await widget.workspace.openSourceRef(ref);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(context.l10n.sourceLinkOpenFailed)),
        );
    }
  }

  void _insertTagIntoComposer(String tag) {
    final text = _composer.text;
    final prefix = text.isEmpty || text.endsWith(' ') || text.endsWith('\n')
        ? ''
        : ' ';
    final insertion = tag.isEmpty ? '$prefix#' : '$prefix#$tag ';
    final nextText = '$text$insertion';
    _composer.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextText.length),
    );
    _composerFocus.requestFocus();
  }

  Widget _buildTagFilterStrip(BuildContext context, {required bool wide}) {
    final tags = memoController.tags;
    final activeTag = memoController.selectedTag;
    if (tags.isEmpty && activeTag == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final tagStripHeight = MediaQuery.textScalerOf(
      context,
    ).scale(36.0).clamp(36.0, 64.0);
    final hPad = _paneHPad(context, wide: wide);
    return SizedBox(
      height: tagStripHeight,
      child: MeowoHorizontalFade(
        fadeColor: MeowoSurface.pageColor(scheme),
        leadingWidth: 20,
        trailingWidth: 26,
        child: ListView(
          key: const ValueKey('memo-tag-filter-strip'),
          scrollDirection: Axis.horizontal,
          padding: EdgeInsetsDirectional.fromSTEB(
            hPad,
            0,
            wide ? hPad : 26,
            0,
          ),
          children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 6),
            child: ChoiceChip(
              key: const ValueKey('memo-tag-all'),
              label: Text(l10n.memoTagsAll),
              selected: activeTag == null,
              visualDensity: VisualDensity.compact,
              onSelected: (_) {
                unawaited(HapticFeedback.selectionClick());
                memoController.setTag(null);
              },
            ),
          ),
          for (final entry in tags)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: ChoiceChip(
                key: ValueKey('memo-tag-chip-${entry.tag}'),
                label: Text('#${entry.tag} · ${entry.count}'),
                selected: activeTag == entry.tag,
                visualDensity: VisualDensity.compact,
                selectedColor: scheme.primaryContainer,
                onSelected: (_) {
                  unawaited(HapticFeedback.selectionClick());
                  memoController.setTag(
                    activeTag == entry.tag ? null : entry.tag,
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _dayHeaderLabel(
    AppLocalizations l10n,
    int epochMs,
    DateTime today,
    DateTime yesterday,
  ) {
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    final date = DateTime(dt.year, dt.month, dt.day);
    if (date == today) return l10n.memoToday;
    if (date == yesterday) return l10n.memoYesterday;
    return formatIsoDate(dt);
  }

  List<_TimelineEntry> _timelineEntriesFor(
    AppLocalizations l10n,
    List<MemoItemModel> memos,
  ) {
    final now = DateTime.now();
    final dayKey = '${now.year}-${now.month}-${now.day}';
    final todayLabel = l10n.memoToday;
    final yesterdayLabel = l10n.memoYesterday;
    if (identical(_cachedTimelineMemos, memos) &&
        _cachedTimelineDayKey == dayKey &&
        _cachedTimelineTodayLabel == todayLabel &&
        _cachedTimelineYesterdayLabel == yesterdayLabel) {
      return _cachedTimelineEntries;
    }
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final entries = <_TimelineEntry>[];
    String? lastDay;
    for (final m in memos) {
      final day = _dayHeaderLabel(l10n, m.createdAt, today, yesterday);
      if (day != lastDay) {
        entries.add(_TimelineEntry.day(day));
        lastDay = day;
      }
      entries.add(_TimelineEntry.memo(m));
    }
    _cachedTimelineMemos = memos;
    _cachedTimelineDayKey = dayKey;
    _cachedTimelineTodayLabel = todayLabel;
    _cachedTimelineYesterdayLabel = yesterdayLabel;
    _cachedTimelineEntries = entries;
    return entries;
  }

  MarkdownStyleSheet _bubbleStyleSheetFor(ThemeData theme) {
    if (_cachedBubbleStyleSheet != null && _cachedStyleTheme == theme) {
      return _cachedBubbleStyleSheet!;
    }
    final scheme = theme.colorScheme;
    _cachedStyleTheme = theme;
    _cachedBubbleStyleSheet = MarkdownStyleSheet.fromTheme(theme).copyWith(
      p: MeowoType.bodyStyle(scheme.onSurface).copyWith(height: 1.48),
      codeblockDecoration: BoxDecoration(
        color: MeowoSurface.blockColor(scheme),
        borderRadius: BorderRadius.circular(MeowoRadius.xs),
      ),
    );
    return _cachedBubbleStyleSheet!;
  }

  String _timeLabel(int epochMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  Widget _buildSearchField(BuildContext context) {
    final l10n = context.l10n;
    return MeowoPillSearchField(
      fieldKey: const ValueKey('memo-search-input'),
      controller: _search,
      hintText: l10n.memoSearchHint,
      clearTooltip: l10n.clearSelection,
      onChanged: (value) {
        _searchDebounce?.cancel();
        _searchDebounce = Timer(const Duration(milliseconds: 180), () {
          if (mounted) unawaited(memoController.setQueryAsync(value));
        });
      },
      onClear: () {
        _searchDebounce?.cancel();
        _search.clear();
        unawaited(memoController.setQueryAsync(''));
      },
    );
  }

  Widget _buildPinFilterSwitch(BuildContext context) {
    final l10n = context.l10n;
    return SizedBox(
      width: 132,
      child: MeowoSegmentedControl<bool>(
        height: 32,
        value: memoController.pinnedOnly,
        onChanged: (next) {
          if (next != memoController.pinnedOnly) {
            memoController.togglePinnedOnly();
          }
        },
        segments: [
          MeowoSegment(value: false, label: l10n.allDocuments),
          MeowoSegment(value: true, label: l10n.memoPinnedOnly),
        ],
      ),
    );
  }

  Widget _buildComposer(
    BuildContext context, {
    required bool wide,
    bool floating = false,
  }) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final isLight = scheme.brightness == Brightness.light;
    final hPad = _paneHPad(context, wide: wide);
    final shortViewport = MediaQuery.sizeOf(context).height < 520;
    final btnConstraints = BoxConstraints(
      minWidth: 38,
      minHeight: shortViewport ? 28 : 34,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        hPad,
        shortViewport ? 2 : 4,
        hPad,
        shortViewport ? 4 : 8,
      ),
      child: Container(
        padding: EdgeInsets.fromLTRB(
          6,
          shortViewport ? 5 : 8,
          8,
          shortViewport ? 4 : 8,
        ),
        decoration: BoxDecoration(
          color: floating
              ? MeowoSurface.floatingColor(
                  scheme,
                ).withValues(alpha: isLight ? 0.94 : 0.92)
              : MeowoSurface.cardColor(scheme),
          borderRadius: BorderRadius.circular(22),
          border: MeowoSurface.hairlineBorder(context, strong: true),
          boxShadow: MeowoSurface.elevatedShadows(context, floating: floating),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MeowoReveal(
              visible: _staged.isNotEmpty,
              slideOffset: const Offset(0, 0.2),
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                height: 76,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(8, 10, 12, 8),
                  itemCount: _staged.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final item = _staged[index];
                    return Padding(
                      padding: const EdgeInsets.only(top: 2, right: 2),
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          if (item.isImage)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(MeowoRadius.sm),
                              child: SizedBox(
                                width: 56,
                                height: 56,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Image.file(
                                      File(item.picked.path),
                                      fit: BoxFit.cover,
                                      cacheWidth: 160,
                                      errorBuilder: (_, _, _) => Container(
                                        color: MeowoSurface.blockColor(scheme),
                                        child: const Icon(Icons.image_outlined),
                                      ),
                                    ),
                                    MeowoSurface.imageInnerOutline(
                                      context,
                                      borderRadius: BorderRadius.circular(
                                        MeowoRadius.sm,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          else
                            Container(
                              height: 56,
                              constraints: const BoxConstraints(maxWidth: 156),
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              decoration: BoxDecoration(
                                color: MeowoSurface.blockColor(scheme),
                                borderRadius: BorderRadius.circular(
                                  MeowoRadius.sm,
                                ),
                                border: MeowoSurface.hairlineBorder(context),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.attach_file,
                                    size: MeowoIconSize.xs,
                                    color: scheme.primary,
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      item.picked.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: MeowoType.captionStyle(
                                        scheme.onSurface,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          Positioned(
                            right: -6,
                            top: -6,
                            child: GestureDetector(
                              key: ValueKey('memo-staged-remove-$index'),
                              onTap: () => _removeStaged(index),
                              child: Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                  color: scheme.inverseSurface,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: scheme.surface,
                                    width: 1.5,
                                  ),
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
                      ),
                    );
                  },
                ),
              ),
            ),
            MeowoReveal(
              visible: _showFormatBar && !memoController.readOnly,
              slideOffset: const Offset(0, 0.25),
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                height: 36,
                child: MeowoHorizontalFade(
                  fadeColor: MeowoSurface.cardColor(scheme),
                  leadingWidth: 12,
                  trailingWidth: 18,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.only(
                      bottom: 8,
                      left: 6,
                      right: 14,
                    ),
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
                      _MiniMdChip('#tag', () => _insertTagIntoComposer('')),
                    ],
                  ),
                ),
              ),
            ),
            WikiLinkSuggestionBar(
              controller: _composer,
              documents: widget.workspace.allActiveDocuments,
              onInserted: () => _composerFocus.requestFocus(),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: MeowoSurface.blockColor(scheme),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: TextField(
                      key: const ValueKey('memo-composer-input'),
                      controller: _composer,
                      focusNode: _composerFocus,
                      enabled: !memoController.readOnly,
                      minLines: 1,
                      maxLines: shortViewport ? 3 : 5,
                      keyboardType: TextInputType.multiline,
                      style: MeowoType.bodyStyle(scheme.onSurface),
                      decoration: InputDecoration(
                        hintText: l10n.memoComposerHint,
                        hintMaxLines: 1,
                        hintStyle: MeowoType.bodyStyle(scheme.onSurfaceVariant),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                          vertical: shortViewport ? 7 : 10,
                        ),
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
                    return MeowoPressScale(
                      enabled: canSend,
                      child: FilledButton(
                        key: const ValueKey('memo-composer-send'),
                        onPressed: canSend ? _send : null,
                        style: FilledButton.styleFrom(
                          shape: const CircleBorder(),
                          minimumSize: const Size(40, 40),
                          padding: EdgeInsets.zero,
                        ),
                        child: memoController.sending
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(
                                Icons.arrow_upward_rounded,
                                size: MeowoIconSize.md,
                              ),
                      ),
                    );
                  },
                ),
              ],
            ),
            if (!memoController.readOnly) ...[
              if (!shortViewport) const SizedBox(height: 2),
              Row(
                children: [
                  IconButton(
                    key: const ValueKey('memo-composer-image-btn'),
                    tooltip: l10n.memoAddImage,
                    constraints: btnConstraints,
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _pickAttachment(imageOnly: true),
                    icon: const Icon(
                      Icons.image_outlined,
                      size: MeowoIconSize.md,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('memo-composer-sketch-btn'),
                    tooltip: l10n.memoSketchAction,
                    constraints: btnConstraints,
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    onPressed: _openSketchPad,
                    icon: const Icon(
                      Icons.draw_outlined,
                      size: MeowoIconSize.md,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('memo-composer-file-btn'),
                    tooltip: l10n.memoAddAttachment,
                    constraints: btnConstraints,
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _pickAttachment(imageOnly: false),
                    icon: const Icon(
                      Icons.attach_file,
                      size: MeowoIconSize.md,
                    ),
                  ),
                  if (memoController.tags.isNotEmpty)
                    MeowoAnchoredMenuButton<String>(
                      key: const ValueKey('memo-composer-tag-btn'),
                      tooltip: l10n.memoInsertTag,
                      visualDensity: VisualDensity.compact,
                      iconConstraints: btnConstraints,
                      icon: const Icon(
                        Icons.tag_rounded,
                        size: MeowoIconSize.md,
                      ),
                      onSelected: _insertTagIntoComposer,
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: '',
                          child: MeowoMenuRow(
                            icon: Icons.add,
                            label: l10n.memoInsertTag,
                          ),
                        ),
                        const PopupMenuDivider(),
                        for (final t in memoController.tags.take(12))
                          PopupMenuItem(
                            value: t.tag,
                            child: Text('#${t.tag} (${t.count})'),
                          ),
                      ],
                    )
                  else
                    IconButton(
                      key: const ValueKey('memo-composer-tag-btn'),
                      tooltip: l10n.memoInsertTag,
                      constraints: btnConstraints,
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _insertTagIntoComposer(''),
                      icon: const Icon(
                        Icons.tag_rounded,
                        size: MeowoIconSize.md,
                      ),
                    ),
                  IconButton(
                    key: const ValueKey('memo-composer-md-toggle'),
                    tooltip: l10n.memoMarkdownBar,
                    constraints: btnConstraints,
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        setState(() => _showFormatBar = !_showFormatBar),
                    icon: Icon(
                      Icons.text_format,
                      size: MeowoIconSize.md,
                      color: _showFormatBar ? scheme.primary : null,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bubbleStyleSheet = _bubbleStyleSheetFor(theme);
    final width = MediaQuery.sizeOf(context).width;
    final wide = !widget.showWideSidebar ||
        (widget.showPortraitChrome && width >= 900);
    final compactWide = width < 960;
    final shortViewport = MediaQuery.sizeOf(context).height < 520;
    final hPad = _paneHPad(context, wide: wide);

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

        final visibleMemoIds = {for (final m in memos) m.id};
        _memoItemKeys.removeWhere((id, _) => !visibleMemoIds.contains(id));
        final selectedMemos = _selectionMode
            ? [
                for (final m in memos)
                  if (_selectedIds.contains(m.id)) m,
              ]
            : const <MemoItemModel>[];

        final entries = _timelineEntriesFor(l10n, memos);
        final usePortraitOverlayHeader =
            !wide && !widget.showPortraitChrome && widget.topContentInset > 0;
        final subheaderRow = !wide
            ? Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 36.0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          memoController.pinnedOnly
                              ? '${l10n.memoPinnedOnly} · ${memoCountText(l10n, memos.length)}'
                              : memoCountText(l10n, memos.length),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeowoType.labelStyle(
                            scheme.onSurfaceVariant,
                            tabularFigures: true,
                          ),
                        ),
                      ),
                      if (!memoController.readOnly && memos.isNotEmpty) ...[
                        IconButton(
                          key: const ValueKey('memo-select-toggle'),
                          tooltip: _selectionMode ? l10n.close : l10n.select,
                          visualDensity: VisualDensity.compact,
                          constraints: MeowoControl.toolbarIconConstraints,
                          onPressed: _selectionMode
                              ? _exitSelectionMode
                              : _enterSelectionMode,
                          icon: Icon(
                            _selectionMode
                                ? Icons.close_rounded
                                : Icons.checklist_rounded,
                            size: MeowoIconSize.md,
                            color: _selectionMode ? scheme.primary : null,
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      _buildPinFilterSwitch(context),
                    ],
                  ),
                ),
              )
            : null;
        final allSelectedInMemo =
            memos.isNotEmpty && selectedMemos.length == memos.length;
        final compactSelectionHeaderRow = usePortraitOverlayHeader
            ? Padding(
                key: const ValueKey('memo-selection-header'),
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 36.0),
                  child: Row(
                    children: [
                      IconButton(
                        key: const ValueKey('memo-select-close'),
                        tooltip: l10n.close,
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: MeowoControl.toolbarIconConstraints,
                        onPressed: _exitSelectionMode,
                        icon: const Icon(
                          Icons.close_rounded,
                          size: MeowoIconSize.sm,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          l10n.selectedCount(selectedMemos.length),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeowoType.labelStyle(
                            scheme.onSurface,
                            weight: FontWeight.w600,
                            tabularFigures: true,
                          ),
                        ),
                      ),
                      TextButton(
                        key: const ValueKey('memo-select-all'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: memos.isEmpty
                            ? null
                            : () {
                                setState(() {
                                  if (allSelectedInMemo) {
                                    _selectedIds.clear();
                                  } else {
                                    _selectedIds
                                      ..clear()
                                      ..addAll(memos.map((m) => m.id));
                                  }
                                });
                              },
                        child: Text(
                          allSelectedInMemo
                              ? l10n.clearSelection
                              : l10n.selectAll,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : null;
        final selectionHeaderWidget = MeowoReveal(
          visible: _selectionMode,
          slideOffset: const Offset(0, -0.2),
          alignment: Alignment.topCenter,
          child: _selectionMode
              ? _buildSelectionHeaderBar(
                  context,
                  memos: memos,
                  selectedMemos: selectedMemos,
                  wide: wide,
                )
              : const SizedBox.shrink(),
        );
        final tagStripWidget = _buildTagFilterStrip(context, wide: wide);
        final tagStripSpacer =
            (memoController.tags.isNotEmpty ||
                memoController.selectedTag != null)
            ? const SizedBox(height: 4)
            : const SizedBox.shrink();
        final usePortraitImmersiveBottom = !wide && !widget.showPortraitChrome;
        final pageColor = MeowoSurface.pageColor(scheme);
        final listTopPad =
            (shortViewport ? 2.0 : 4.0) +
            (usePortraitOverlayHeader
                ? widget.topContentInset + _portraitPinnedHeaderHeight
                : 0.0);
        final stableBottomBarHeight = math.max(
          _portraitComposerHeight,
          _portraitBottomBarHeight,
        );
        final listBottomPad = usePortraitImmersiveBottom
            ? stableBottomBarHeight + widget.bottomContentInset + 10.0
            : (shortViewport ? 8.0 : 16.0);
        final mainFeedContent = memos.isEmpty
            ? Padding(
                padding: EdgeInsets.only(
                  top: usePortraitOverlayHeader
                      ? widget.topContentInset + _portraitPinnedHeaderHeight
                      : 0.0,
                  bottom: usePortraitImmersiveBottom
                      ? stableBottomBarHeight + widget.bottomContentInset
                      : 0.0,
                ),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          memoController.query.trim().isNotEmpty
                              ? Icons.search_off_rounded
                              : Icons.chat_bubble_outline_rounded,
                          size: 56,
                          color: scheme.outline,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          memoController.query.trim().isNotEmpty
                              ? l10n.searchNoResults
                              : l10n.memoEmptyTitle,
                          style: Theme.of(context).textTheme.titleMedium,
                          textAlign: TextAlign.center,
                        ),
                        if (memoController.query.trim().isEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            l10n.memoEmptyBody,
                            textAlign: TextAlign.center,
                            style: MeowoType.bodyStyle(
                              scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              )
            : ListView.builder(
                controller: _scroll,
                padding: EdgeInsets.fromLTRB(
                  hPad,
                  listTopPad,
                  hPad,
                  listBottomPad,
                ),
                itemCount: entries.length + (memoController.hasMore ? 1 : 0),
                itemBuilder: (context, rawIndex) {
                  if (memoController.hasMore && rawIndex == 0) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Center(
                        child: TextButton.icon(
                          key: const ValueKey('memo-load-earlier'),
                          onPressed: memoController.loadingMore
                              ? null
                              : () => unawaited(memoController.loadMoreOlder()),
                          icon: memoController.loadingMore
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.history_rounded, size: 16),
                          label: Text(l10n.memoLoadEarlier),
                        ),
                      ),
                    );
                  }
                  final index = rawIndex - (memoController.hasMore ? 1 : 0);
                  final entry = entries[index];
                  if (entry.dayLabel != null) {
                    return Padding(
                      padding: EdgeInsets.symmetric(
                        vertical: shortViewport ? 5 : 10,
                      ),
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: MeowoSurface.blockColor(
                              scheme,
                            ).withValues(alpha: 0.8),
                            borderRadius: BorderRadius.circular(
                              MeowoRadius.pill,
                            ),
                          ),
                          child: Text(
                            entry.dayLabel!,
                            style: MeowoType.badgeStyle(
                              scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    );
                  }
                  final memo = entry.memo!;
                  final isSelected =
                      _selectionMode && _selectedIds.contains(memo.id);
                  final isHighlighted = _highlightedMemoId == memo.id;
                  final nextEntry = index + 1 < entries.length
                      ? entries[index + 1]
                      : null;
                  final groupedWithNext =
                      nextEntry?.memo != null &&
                      (nextEntry!.memo!.createdAt - memo.createdAt).abs() <
                          180000;
                  final bottomGap = groupedWithNext ? 5.0 : 12.0;
                  final bubbleCard = _MemoBubbleCard(
                    key: ValueKey('memo-bubble-${memo.id}'),
                    memo: memo,
                    controller: memoController,
                    styleSheet: bubbleStyleSheet,
                    timeLabel: _timeLabel(memo.createdAt),
                    readOnly: memoController.readOnly,
                    selectionMode: _selectionMode,
                    selected: isSelected,
                    highlighted: isHighlighted,
                    onTap: _selectionMode
                        ? () => _toggleSelectMemo(memo.id)
                        : () => _openDetail(memo),
                    onLongPress: memoController.readOnly
                        ? null
                        : () {
                            if (!_selectionMode) {
                              _enterSelectionMode(memo.id);
                            } else {
                              _toggleSelectMemo(memo.id);
                            }
                          },
                    onWikiLinkTap: (target) => unawaited(
                      openOrCreateWikiLink(
                        context,
                        widget.workspace,
                        target,
                      ),
                    ),
                    onTogglePin: () => _guard(
                      () => memoController.togglePinned(memo),
                    ),
                    onCopyMarkdown: () {
                      final combined = memo.detailMarkdown.trim().isNotEmpty
                          ? '${memo.basicMarkdown}\n\n---\n\n${memo.detailMarkdown}'
                          : memo.basicMarkdown;
                      unawaited(
                        Clipboard.setData(ClipboardData(text: combined)),
                      );
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(SnackBar(content: Text(l10n.copied)));
                    },
                    onCreateTodo: () => _createTodoFromMemo(memo),
                    onTapTag: (tag) => memoController.setTag(
                      memoController.selectedTag == tag ? null : tag,
                    ),
                    onOpenSourceRef: memo.sourceRef != null
                        ? () => unawaited(_openSourceRef(memo.sourceRef!))
                        : null,
                    onPromoteToNote: () => _promoteMemo(memo),
                    onDelete: () => _confirmDeleteMemo(memo),
                  );
                  return KeyedSubtree(
                    key: _keyForMemo(memo.id),
                    child: Padding(
                      padding: EdgeInsets.only(bottom: bottomGap),
                      child: MeowoSwipeActionTile(
                        key: ValueKey('memo-swipe-${memo.id}'),
                        actionRadius: MeowoRadius.lg,
                        triggerExtent: 68.0,
                        maxExtent: 112.0,
                        startAction: (memoController.readOnly || _selectionMode)
                            ? null
                            : MeowoSwipeAction(
                                icon: memo.pinned
                                    ? Icons.push_pin_outlined
                                    : Icons.push_pin,
                                label: memo.pinned
                                    ? l10n.memoUnpin
                                    : l10n.memoPin,
                                backgroundColor: scheme.primaryContainer,
                                foregroundColor: scheme.onPrimaryContainer,
                                onTriggered: () async {
                                  unawaited(HapticFeedback.selectionClick());
                                  await _guard(
                                    () => memoController.togglePinned(memo),
                                  );
                                },
                              ),
                        endAction: (memoController.readOnly || _selectionMode)
                            ? null
                            : MeowoSwipeAction(
                                icon: Icons.delete_outline,
                                label: l10n.delete,
                                backgroundColor: scheme.errorContainer,
                                foregroundColor: scheme.onErrorContainer,
                                onTriggered: () async {
                                  unawaited(HapticFeedback.mediumImpact());
                                  await _confirmDeleteMemo(memo);
                                },
                              ),
                        child: SizedBox(
                          width: double.infinity,
                          child: bubbleCard,
                        ),
                      ),
                    ),
                  );
                },
              );

        return ColoredBox(
          color: MeowoSurface.pageColor(scheme),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (memoController.readOnly && (wide || widget.showPortraitChrome))
                const MeowoReadOnlyBanner(),
              if (wide) ...[
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    hPad,
                    shortViewport ? 8 : (compactWide ? 12 : 22),
                    hPad,
                    shortViewport ? 4 : (compactWide ? 6 : 10),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.navMemo,
                              style: Theme.of(context).textTheme.headlineSmall,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              memoCountText(l10n, memos.length),
                              style: MeowoType.captionStyle(
                                scheme.onSurfaceVariant,
                                tabularFigures: true,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!memoController.readOnly && memos.isNotEmpty) ...[
                        IconButton(
                          key: const ValueKey('memo-select-toggle'),
                          tooltip: _selectionMode ? l10n.close : l10n.select,
                          onPressed: _selectionMode
                              ? _exitSelectionMode
                              : _enterSelectionMode,
                          icon: Icon(
                            _selectionMode
                                ? Icons.close_rounded
                                : Icons.checklist_rounded,
                            size: MeowoIconSize.md,
                            color: _selectionMode ? scheme.primary : null,
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      _buildPinFilterSwitch(context),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: compactWide ? 176 : 240,
                        child: _buildSearchField(context),
                      ),
                      if (widget.showWideSidebar) ...[
                        const SizedBox(width: 6),
                        IconButton(
                          tooltip: l10n.settings,
                          onPressed: () => showMeowoSettingsDialog(
                            context,
                            widget.workspace,
                          ),
                          icon: const Icon(Icons.settings_outlined),
                        ),
                      ],
                    ],
                  ),
                ),
              ] else if (!usePortraitOverlayHeader) ...[
                if (widget.showPortraitChrome) ...[
                  MeowoHomeTopBar(workspace: widget.workspace),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 2, 14, 4),
                    child: _buildSearchField(context),
                  ),
                ],
                subheaderRow!,
              ],
              if (!usePortraitOverlayHeader) ...[
                selectionHeaderWidget,
                tagStripWidget,
                tagStripSpacer,
              ],
              Expanded(
                child: (usePortraitOverlayHeader || usePortraitImmersiveBottom)
                    ? Stack(
                        fit: StackFit.expand,
                        children: [
                          mainFeedContent,
                          if (usePortraitOverlayHeader)
                            Positioned(
                              top: 0,
                              left: 0,
                              right: 0,
                              child: ValueListenableBuilder<double>(
                                valueListenable:
                                    widget.topHeaderCollapseOffset ??
                                    _kZeroHeaderCollapse,
                                child: MeowoHeightReporter(
                                  onHeightChanged: (h) {
                                    if (!mounted ||
                                        (h - _portraitPinnedHeaderHeight)
                                                .abs() <=
                                            0.5) {
                                      return;
                                    }
                                    setState(
                                      () => _portraitPinnedHeaderHeight = h,
                                    );
                                  },
                                  child: ColoredBox(
                                    color: pageColor,
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        _selectionMode
                                            ? compactSelectionHeaderRow!
                                            : subheaderRow!,
                                        tagStripWidget,
                                        tagStripSpacer,
                                      ],
                                    ),
                                  ),
                                ),
                                builder: (context, collapsePx, child) {
                                  final dy =
                                      (widget.topContentInset - collapsePx)
                                          .clamp(0.0, widget.topContentInset);
                                  return Transform.translate(
                                    offset: Offset(0, dy),
                                    child: child,
                                  );
                                },
                              ),
                            ),
                          if (usePortraitImmersiveBottom) ...[
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              height:
                                  _portraitBottomBarHeight +
                                  widget.bottomContentInset +
                                  20.0,
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        pageColor.withValues(alpha: 0.0),
                                        pageColor.withValues(alpha: 0.58),
                                        pageColor.withValues(alpha: 0.90),
                                      ],
                                      stops: const [0.0, 0.55, 1.0],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: widget.bottomContentInset,
                              child: MeowoHeightReporter(
                                onHeightChanged: (h) {
                                  if (!mounted) return;
                                  if (!_selectionMode &&
                                      (h - _portraitComposerHeight).abs() >
                                          0.5) {
                                    _portraitComposerHeight = h;
                                  }
                                  if ((h - _portraitBottomBarHeight).abs() <=
                                      0.5) {
                                    return;
                                  }
                                  final wasNearBottom =
                                      _scroll.hasClients &&
                                      (_scroll.position.maxScrollExtent -
                                              _scroll.position.pixels) <=
                                          64.0;
                                  setState(() => _portraitBottomBarHeight = h);
                                  if (wasNearBottom && !_selectionMode) {
                                    WidgetsBinding.instance
                                        .addPostFrameCallback(
                                          (_) => _scrollToBottom(jump: true),
                                        );
                                  }
                                },
                                child: _selectionMode
                                    ? _buildBatchActionBar(
                                        context,
                                        selectedMemos: selectedMemos,
                                        wide: wide,
                                        floating: true,
                                      )
                                    : _buildComposer(
                                        context,
                                        wide: wide,
                                        floating: true,
                                      ),
                              ),
                            ),
                          ],
                        ],
                      )
                    : mainFeedContent,
              ),
              if (!usePortraitImmersiveBottom)
                if (_selectionMode)
                  _buildBatchActionBar(
                    context,
                    selectedMemos: selectedMemos,
                    wide: wide,
                  )
                else
                  _buildComposer(context, wide: wide),
            ],
          ),
        );
      },
    );
  }
}

class _TimelineEntry {
  const _TimelineEntry.day(this.dayLabel) : memo = null;
  const _TimelineEntry.memo(this.memo) : dayLabel = null;
  final String? dayLabel;
  final MemoItemModel? memo;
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
        borderRadius: BorderRadius.circular(MeowoRadius.xs),
        child: InkWell(
          borderRadius: BorderRadius.circular(MeowoRadius.xs),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Center(
              child: icon != null
                  ? Icon(icon, size: MeowoIconSize.xs, color: scheme.onSurface)
                  : Text(
                      label!,
                      style: MeowoType.captionStyle(
                        scheme.onSurface,
                        weight: FontWeight.w600,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

const BorderRadius _kMemoBubbleRadius = BorderRadius.all(
  Radius.circular(MeowoRadius.lg),
);

class _MemoBubbleCard extends StatelessWidget {
  const _MemoBubbleCard({
    super.key,
    required this.memo,
    required this.controller,
    required this.styleSheet,
    required this.timeLabel,
    required this.readOnly,
    this.selectionMode = false,
    this.selected = false,
    this.highlighted = false,
    required this.onTap,
    this.onLongPress,
    this.onWikiLinkTap,
    required this.onTogglePin,
    required this.onCopyMarkdown,
    required this.onCreateTodo,
    required this.onTapTag,
    this.onOpenSourceRef,
    required this.onPromoteToNote,
    required this.onDelete,
  });

  static final RegExp _kHeadingPrefixRe = RegExp(r'^#{1,6}\s+');

  final MemoItemModel memo;
  final MemoController controller;
  final MarkdownStyleSheet styleSheet;
  final String timeLabel;
  final bool readOnly;
  final bool selectionMode;
  final bool selected;
  final bool highlighted;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final ValueChanged<String>? onWikiLinkTap;
  final VoidCallback onTogglePin;
  final VoidCallback onCopyMarkdown;
  final VoidCallback onCreateTodo;
  final ValueChanged<String> onTapTag;
  final VoidCallback? onOpenSourceRef;
  final VoidCallback onPromoteToNote;
  final VoidCallback onDelete;

  String _detailPreviewLine(AppLocalizations l10n) {
    final trimmed = memo.detailMarkdown.trim();
    if (trimmed.isNotEmpty) {
      final firstLine = trimmed
          .split('\n')
          .map((l) => l.replaceFirst(_kHeadingPrefixRe, '').trim())
          .firstWhere((l) => l.isNotEmpty, orElse: () => '');
      if (firstLine.isNotEmpty) return firstLine;
    }
    final parts = <String>[l10n.memoHasDetail];
    if (memo.detailImages.isNotEmpty) {
      parts.add(l10n.memoImagesCount(memo.detailImages.length));
    }
    if (memo.detailFiles.isNotEmpty) {
      parts.add(l10n.memoFilesCount(memo.detailFiles.length));
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final isLight = scheme.brightness == Brightness.light;
    final bubbleColor = (selected || highlighted)
        ? Color.alphaBlend(
            scheme.primaryContainer.withValues(alpha: isLight ? 0.55 : 0.42),
            MeowoSurface.cardColor(scheme),
          )
        : memo.pinned
        ? Color.alphaBlend(
            scheme.primaryContainer.withValues(alpha: isLight ? 0.36 : 0.26),
            MeowoSurface.cardColor(scheme),
          )
        : Color.alphaBlend(
            scheme.primaryContainer.withValues(alpha: isLight ? 0.16 : 0.12),
            MeowoSurface.cardColor(scheme),
          );

    final basicImages = memo.basicImages;
    final basicFiles = memo.basicFiles;

    return MeowoPressScale(
      child: Material(
        color: bubbleColor,
        shape: RoundedRectangleBorder(
          borderRadius: _kMemoBubbleRadius,
          side: BorderSide(
            color: (selected || highlighted)
                ? scheme.primary
                : memo.pinned
                ? scheme.primary.withValues(alpha: 0.42)
                : MeowoSurface.dividerColor(scheme),
            width: highlighted
                ? 2.0
                : (selected ? 1.6 : (memo.pinned ? 1.15 : 0.75)),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
                onTap: onTap,
                onLongPress: onLongPress,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 12, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IgnorePointer(
                        ignoring: selectionMode,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                      if (memo.basicMarkdown.trim().isNotEmpty)
                        MeowoRichMarkdownView(
                          data: memo.basicMarkdown,
                          shrinkWrap: true,
                          onWikiLinkTap: onWikiLinkTap == null
                              ? null
                              : (target) {
                                  if (!selectionMode) onWikiLinkTap!(target);
                                },
                          onMarkdownChanged: controller.readOnly
                              ? null
                              : (next) {
                                  if (selectionMode) return;
                                  unawaited(HapticFeedback.selectionClick());
                                  controller.updateMemo(
                                    id: memo.id,
                                    basicMarkdown: next,
                                  );
                                },
                          styleSheet: styleSheet,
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
                                avatar: const Icon(
                                  Icons.attach_file,
                                  size: MeowoIconSize.xs,
                                ),
                                label: Text(
                                  file.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: MeowoType.captionStyle(
                                    scheme.onSurface,
                                  ),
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
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: MeowoSurface.cardColor(scheme)
                                .withValues(alpha: isLight ? 0.85 : 0.55),
                            borderRadius: BorderRadius.circular(MeowoRadius.sm),
                            border: MeowoSurface.hairlineBorder(context),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.article_outlined,
                                size: MeowoIconSize.xs,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  _detailPreviewLine(l10n),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: MeowoType.captionStyle(
                                    scheme.onSurface,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 2),
                              Icon(
                                Icons.chevron_right,
                                size: MeowoIconSize.xs,
                                color: scheme.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (memo.sourceRef != null && onOpenSourceRef != null) ...[
                        const SizedBox(height: 8),
                        SourceRefChip(
                          sourceRef: memo.sourceRef!,
                          onTap: onOpenSourceRef!,
                          compact: true,
                        ),
                      ],
                      if (memo.tags.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 5,
                          runSpacing: 4,
                          children: [
                            for (final tag in memo.tags)
                              InkWell(
                                borderRadius: BorderRadius.circular(100),
                                onTap: () => onTapTag(tag),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: scheme.surfaceContainerHighest
                                        .withValues(alpha: 0.72),
                                    borderRadius: BorderRadius.circular(100),
                                  ),
                                  child: Text(
                                    '#$tag',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                      color: scheme.primary,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          if (selectionMode) ...[
                            Icon(
                              selected
                                  ? Icons.check_circle_rounded
                                  : Icons.radio_button_unchecked,
                              size: 18,
                              color: selected
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 6),
                          ],
                          if (memo.pinned) ...[
                            Icon(
                              Icons.push_pin,
                              size: 12,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 4),
                          ],
                          Text(
                            timeLabel,
                            style: MeowoType.badgeStyle(
                              scheme.onSurfaceVariant,
                            ).copyWith(
                              fontWeight: FontWeight.w500,
                              fontFeatures: MeowoType.tabular,
                            ),
                          ),
                          const Spacer(),
                          Visibility(
                            visible: !selectionMode,
                            maintainSize: true,
                            maintainAnimation: true,
                            maintainState: true,
                            child: IgnorePointer(
                              ignoring: selectionMode,
                              child: ExcludeFocus(
                                excluding: selectionMode,
                                child: ExcludeSemantics(
                                  excluding: selectionMode,
                                  child: MeowoAnchoredMenuButton<String>(
                                    icon: Icon(
                                      Icons.more_horiz,
                                      size: MeowoIconSize.sm,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    iconConstraints:
                                        MeowoControl.toolbarIconConstraints,
                                    onSelected: (v) {
                                      switch (v) {
                                        case 'detail':
                                          onTap();
                                        case 'pin':
                                          onTogglePin();
                                        case 'copy':
                                          onCopyMarkdown();
                                        case 'todo':
                                          onCreateTodo();
                                        case 'promote':
                                          onPromoteToNote();
                                        case 'delete':
                                          onDelete();
                                      }
                                    },
                                    itemBuilder: (context) => [
                                      PopupMenuItem(
                                        value: 'detail',
                                        child: MeowoMenuRow(
                                          icon: Icons.edit_note_rounded,
                                          label: l10n.memoDetailTitle,
                                        ),
                                      ),
                                      if (!readOnly)
                                        PopupMenuItem(
                                          value: 'pin',
                                          child: MeowoMenuRow(
                                            icon: memo.pinned
                                                ? Icons.push_pin_outlined
                                                : Icons.push_pin,
                                            label: memo.pinned
                                                ? l10n.memoUnpin
                                                : l10n.memoPin,
                                          ),
                                        ),
                                      PopupMenuItem(
                                        value: 'copy',
                                        child: MeowoMenuRow(
                                          icon: Icons.copy_all_outlined,
                                          label: l10n.memoCopyMarkdown,
                                        ),
                                      ),
                                      if (!readOnly) ...[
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
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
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
    final notifier = controller.thumbNotifierFor(documentId, asset.assetId);
    if (notifier.value == null) {
      controller.ensureImageThumb(documentId, asset);
    }
    final radius = BorderRadius.circular(MeowoRadius.sm);
    return Padding(
      padding: onRemove != null
          ? const EdgeInsets.only(top: 8, right: 8)
          : EdgeInsets.zero,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          GestureDetector(
            onTap: () => unawaited(_openFullScreen(context)),
            child: ClipRRect(
              borderRadius: radius,
              child: SizedBox(
                width: size,
                height: size,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(
                      color: MeowoSurface.blockColor(scheme),
                      child: ValueListenableBuilder<ui.Image?>(
                        valueListenable: notifier,
                        builder: (context, img, _) => img != null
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
                    MeowoSurface.imageInnerOutline(context, borderRadius: radius),
                  ],
                ),
              ),
            ),
          ),
          if (onRemove != null)
            Positioned(
              right: -8,
              top: -8,
              child: GestureDetector(
                key: ValueKey('memo-image-remove-${asset.assetId}'),
                onTap: onRemove,
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: scheme.inverseSurface,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: scheme.surface,
                      width: 1.5,
                    ),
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
      ),
    );
  }
}
