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
import '../../ui/batch_action_bar.dart';
import '../../ui/confirm_dialog.dart';
import '../../ui/error_feedback.dart';
import '../../ui/home_chrome.dart';
import '../../ui/motion.dart';
import '../../ui/rich_markdown_view.dart';
import '../../ui/source_ref_chip.dart';
import '../../ui/surfaces.dart';
import '../../ui/text_edit_utils.dart';
import '../../ui/swipe_action_tile.dart';
import '../../ui/tokens.dart';
import '../editor/wiki_link_helper.dart';
import 'memo_controller.dart';
import 'memo_detail_screen.dart';
import 'memo_menu.dart';
import 'memo_sketch_sheet.dart';

part 'memo_widgets.dart';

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
  final Set<StagedMemoAttachment> _inFlightStaged = {};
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
      unawaited(memoController.ensureInitializedAsync());
    }
    _search.text = memoController.query;
    memoController.addListener(_onMemoControllerChanged);
    if (memoController.pendingFocusMemoId != null) {
      _didInitialScroll = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_handlePendingFocus()),
      );
    }
  }

  @override
  void didUpdateWidget(covariant MemoScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.showPortraitChrome && widget.showPortraitChrome) {
      final query = memoController.query;
      if (_search.text != query) {
        _search.value = TextEditingValue(
          text: query,
          selection: TextSelection.collapsed(offset: query.length),
        );
      }
    }
    if (oldWidget.workspace != widget.workspace) {
      oldWidget.workspace.memoController.removeListener(
        _onMemoControllerChanged,
      );
      if (!memoController.initialized) {
        unawaited(memoController.ensureInitializedAsync());
      }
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
    if (!(_searchDebounce?.isActive ?? false) &&
        _search.text != memoController.query) {
      final q = memoController.query;
      _search.value = TextEditingValue(
        text: q,
        selection: TextSelection.collapsed(offset: q.length),
      );
    }
    if (memoController.pendingFocusMemoId != null &&
        memoController.focusGeneration != _handledFocusGen) {
      unawaited(_handlePendingFocus());
    }
  }

  Future<void> _handlePendingFocus() async {
    if (!mounted) return;
    final targetId = memoController.consumePendingFocusMemoId();
    if (targetId == null || targetId.isEmpty) return;
    final generation = memoController.focusGeneration;
    _handledFocusGen = generation;
    _didInitialScroll = true;
    final found = await memoController.revealMemo(targetId);
    if (!mounted || memoController.focusGeneration != generation) return;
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || memoController.focusGeneration != generation) return;
      _scrollToMemo(targetId);
    });
  }

  void _scrollToMemo(
    String memoId, {
    int attempt = 0,
    double? lowPx,
    double? highPx,
  }) {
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
    if (!_scroll.hasClients || attempt >= 8) return;
    final entries = _timelineEntriesFor(context.l10n, memoController.memos);
    final idx = entries.indexWhere((e) => e.memo?.id == memoId);
    if (idx < 0 || entries.isEmpty) return;
    final maxExtent = _scroll.position.maxScrollExtent;
    var lo = (lowPx ?? 0.0).clamp(0.0, maxExtent);
    var hi = (highPx ?? maxExtent).clamp(lo, maxExtent);
    double nextPx;
    if (attempt == 0) {
      final total = entries.length + (memoController.hasMore ? 1 : 0);
      final revIdx = entries.length - 1 - idx;
      final fraction = (revIdx / math.max(1, total - 1)).clamp(0.0, 1.0);
      nextPx = (fraction * maxExtent).clamp(0.0, maxExtent);
    } else {
      final currentPx = _scroll.offset.clamp(0.0, maxExtent);
      int? minVisibleIdx;
      int? maxVisibleIdx;
      for (var i = 0; i < entries.length; i++) {
        final id = entries[i].memo?.id;
        if (id == null) continue;
        if (_memoItemKeys[id]?.currentContext != null) {
          minVisibleIdx ??= i;
          maxVisibleIdx = i;
        }
      }
      if (minVisibleIdx != null && maxVisibleIdx != null) {
        // In a reverse: true ListView, older entries (smaller idx) live at
        // larger scroll offsets, while newer entries live closer to 0.0.
        if (idx < minVisibleIdx) {
          lo = math.max(lo, currentPx);
        } else if (idx > maxVisibleIdx) {
          hi = math.min(hi, currentPx);
        }
      }
      nextPx = ((lo + hi) * 0.5).clamp(0.0, maxExtent);
      if ((nextPx - currentPx).abs() < 4.0) return;
    }
    _scroll.jumpTo(nextPx);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToMemo(
        memoId,
        attempt: attempt + 1,
        lowPx: lo,
        highPx: hi,
      ),
    );
  }

  @override
  void dispose() {
    memoController.removeListener(_onMemoControllerChanged);
    _highlightTimer?.cancel();
    _searchDebounce?.cancel();
    for (final s in _staged) {
      if (!_inFlightStaged.contains(s)) {
        unawaited(discardPickedFile(s.picked));
      }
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
    if (jump || MeowoMotion.reduce(context)) {
      if (_scroll.offset != 0.0) _scroll.jumpTo(0.0);
    } else {
      unawaited(
        _scroll.animateTo(
          0.0,
          duration: MeowoMotion.enterMedium,
          curve: MeowoMotion.standard,
        ),
      );
    }
  }

  Future<void> _guard(FutureOr<void> Function() action) =>
      guardWithErrorSnackBar(context, action);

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
    final rawText = _composer.text;
    final toSend = List<StagedMemoAttachment>.of(_staged);
    _inFlightStaged.addAll(toSend);
    var sent = false;
    try {
      await _guard(() async {
        await memoController.sendMemo(
          basicMarkdown: text,
          attachments: toSend,
        );
        sent = true;
        _inFlightStaged.removeAll(toSend);
        if (!mounted) {
          for (final item in toSend) {
            await discardPickedFile(item.picked);
          }
          return;
        }
        setState(() {
          _staged.removeWhere(toSend.contains);
          if (_composer.text == rawText) _composer.clear();
        });
        // Only discard picked temp files AFTER sendMemo succeeds so a failed
        // send keeps staged files intact on disk for retry.
        for (final item in toSend) {
          if (!_staged.contains(item)) {
            await discardPickedFile(item.picked);
          }
        }
        if (!mounted) return;
        unawaited(HapticFeedback.lightImpact());
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _scrollToBottom(jump: false),
        );
      });
    } finally {
      _inFlightStaged.removeAll(toSend);
      if (!sent && !mounted) {
        for (final item in toSend) {
          await discardPickedFile(item.picked);
        }
      }
    }
  }

  void _wrapComposer(String prefix, String suffix, String placeholder) {
    _composer.value = wrapTextSelection(
      _composer.value,
      prefix: prefix,
      suffix: suffix,
      placeholder: placeholder,
    );
    _composerFocus.requestFocus();
  }

  void _prefixComposerLine(String prefix) {
    _composer.value = insertPrefixOnCurrentLine(_composer.value, prefix);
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
    final ok = await showConfirmDialog(
      context,
      title: l10n.memoDelete,
      content: Text(l10n.memoDeleteConfirm),
      confirmLabel: l10n.delete,
    );
    if (!ok || !mounted) return;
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
    final ok = await showConfirmDialog(
      context,
      title: l10n.memoDelete,
      content: Text(l10n.memoDeleteSelectedConfirm(selected.length)),
      confirmLabel: l10n.delete,
    );
    if (!ok || !mounted) return;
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

  Widget _buildSelectionHeaderBar(
    BuildContext context, {
    required List<MemoItemModel> memos,
    required List<MemoItemModel> selectedMemos,
    required bool wide,
  }) {
    final allSelected =
        memos.isNotEmpty && selectedMemos.length == memos.length;
    return MeowoSelectionHeaderBar(
      barKey: const ValueKey('memo-selection-header'),
      closeKey: const ValueKey('memo-select-close'),
      selectAllKey: const ValueKey('memo-select-all'),
      hPad: paneHorizontalPadding(context, wide: wide),
      selectedCount: selectedMemos.length,
      allSelected: allSelected,
      onClose: _exitSelectionMode,
      onToggleAll: memos.isEmpty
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
    );
  }

  Widget _buildBatchActionBar(
    BuildContext context, {
    required List<MemoItemModel> selectedMemos,
    required bool wide,
    bool floating = false,
  }) {
    final l10n = context.l10n;
    final hPad = paneHorizontalPadding(context, wide: wide);
    final hasSelection = selectedMemos.isNotEmpty;
    final shouldPin = selectedMemos.any((m) => !m.pinned);

    return MeowoBatchActionBar(
      barKey: const ValueKey('memo-batch-bar'),
      hPad: hPad,
      floating: floating,
      children: [
              MeowoBatchActionButton(
                horizontalPadding: 12,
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
              MeowoBatchActionButton(
                horizontalPadding: 12,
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
                        showPlainSnackBar(context, l10n.copied);
                        _exitSelectionMode();
                      },
              ),
              MeowoBatchActionButton(
                horizontalPadding: 12,
                key: const ValueKey('memo-batch-delete'),
                icon: Icons.delete_outline,
                label: l10n.delete,
                destructive: true,
                onPressed: !hasSelection
                    ? null
                    : () => unawaited(_confirmBatchDeleteMemos(selectedMemos)),
              ),
      ],
    );
  }

  Widget _buildAnimatedBottomBar(
    BuildContext context, {
    required List<MemoItemModel> selectedMemos,
    required bool wide,
    bool floating = false,
  }) {
    final reduced = MeowoMotion.reduce(context);
    return AnimatedSwitcher(
      duration: reduced ? Duration.zero : MeowoMotion.enterMedium,
      reverseDuration: reduced ? Duration.zero : MeowoMotion.exitFast,
      switchInCurve: MeowoMotion.standard,
      switchOutCurve: MeowoMotion.exit,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: Alignment.bottomCenter,
        children: [
          ...previousChildren,
          ?currentChild,
        ],
      ),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: reduced
            ? child
            : SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.16),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
      ),
      child: _selectionMode
          ? KeyedSubtree(
              key: const ValueKey('memo-bottom-batch'),
              child: _buildBatchActionBar(
                context,
                selectedMemos: selectedMemos,
                wide: wide,
                floating: floating,
              ),
            )
          : KeyedSubtree(
              key: const ValueKey('memo-bottom-composer'),
              child: _buildComposer(
                context,
                wide: wide,
                floating: floating,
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
      showPlainSnackBar(context, l10n.memoPromotedSuccess);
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
      showPlainSnackBar(context, l10n.memoCreatedTodoNotice);
    });
  }

  Future<void> _openSourceRef(SourceRef ref) async {
    final ok = await widget.workspace.openSourceRef(ref);
    if (!ok && mounted) {
      showPlainSnackBar(context, context.l10n.sourceLinkOpenFailed);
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
    final hPad = paneHorizontalPadding(context, wide: wide);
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
      clearTooltip: l10n.searchClear,
      onChanged: (value) {
        _searchDebounce?.cancel();
        _searchDebounce = Timer(const Duration(milliseconds: 180), () {
          if (mounted) {
            unawaited(_guard(() => memoController.setQueryAsync(value)));
          }
        });
      },
      onClear: () {
        _searchDebounce?.cancel();
        _search.clear();
        unawaited(_guard(() => memoController.setQueryAsync('')));
      },
    );
  }

  Widget _buildPinFilterSwitch(BuildContext context) {
    final l10n = context.l10n;
    final scale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 2.0);
    return SizedBox(
      width: (132.0 * scale).clamp(132.0, 220.0),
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
    final hPad = paneHorizontalPadding(context, wide: wide);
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
        decoration: MeowoSurface.actionBarDecoration(
          context,
          scheme,
          floating: floating,
          radius: 22,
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
                                color: floating
                                    ? MeowoSurface.floatingTileColor(scheme)
                                    : MeowoSurface.blockColor(scheme),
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
                            child: Tooltip(
                              message: l10n.delete,
                              child: Semantics(
                                button: true,
                                label: l10n.delete,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: memoController.sending
                                      ? null
                                      : () => _removeStaged(index),
                                  child: SizedBox(
                                    width: 44,
                                    height: 44,
                                    child: Align(
                                      alignment: Alignment.topRight,
                                      child: Container(
                                        key: ValueKey(
                                          'memo-staged-remove-$index',
                                        ),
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
                height:
                    36 +
                    (MediaQuery.textScalerOf(
                              context,
                            ).scale(MeowoType.caption) -
                            MeowoType.caption)
                        .clamp(0.0, 24.0),
                child: MeowoHorizontalFade(
                  fadeColor: floating
                      ? MeowoSurface.floatingColor(scheme)
                      : MeowoSurface.cardColor(scheme),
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
                      _MiniMdChip(
                        'H1',
                        () => _prefixComposerLine('# '),
                        floating: floating,
                      ),
                      _MiniMdChip(
                        'B',
                        () => _wrapComposer('**', '**', 'bold'),
                        floating: floating,
                      ),
                      _MiniMdChip(
                        'I',
                        () => _wrapComposer('*', '*', 'italic'),
                        floating: floating,
                      ),
                      _MiniMdChip(
                        '</>',
                        () => _wrapComposer('`', '`', 'code'),
                        floating: floating,
                      ),
                      _MiniMdChip(
                        '>',
                        () => _prefixComposerLine('> '),
                        floating: floating,
                      ),
                      _MiniMdChip(
                        '•',
                        () => _prefixComposerLine('- '),
                        floating: floating,
                      ),
                      _MiniMdChip.icon(
                        icon: Icons.check_box_outlined,
                        onTap: () => _prefixComposerLine('- [ ] '),
                        floating: floating,
                      ),
                      _MiniMdChip(
                        '#tag',
                        () => _insertTagIntoComposer(''),
                        floating: floating,
                      ),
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
                    constraints: const BoxConstraints(minHeight: 40),
                    alignment: AlignmentDirectional.centerStart,
                    decoration: BoxDecoration(
                      color: floating
                          ? MeowoSurface.floatingTileColor(scheme)
                          : MeowoSurface.blockColor(scheme),
                      borderRadius: BorderRadius.circular(20),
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
                      decoration: MeowoSurface.borderlessInputDecoration(
                        hintText: l10n.memoComposerHint,
                        hintMaxLines: 1,
                        hintStyle: MeowoType.bodyStyle(scheme.onSurfaceVariant),
                        contentPadding: EdgeInsets.symmetric(
                          vertical: shortViewport ? 7 : 9,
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
                          fixedSize: const Size(40, 40),
                          minimumSize: const Size(40, 40),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
    final hPad = paneHorizontalPadding(context, wide: wide);

    return ListenableBuilder(
      listenable: memoController,
      builder: (context, _) {
        final memos = memoController.memos;
        if (!_didInitialScroll && memos.isNotEmpty) {
          _didInitialScroll = true;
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
                              ? '${l10n.memoPinnedOnly} · ${memoCountText(l10n, memoController.total)}'
                              : memoCountText(l10n, memoController.total),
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
                          icon: MeowoIconSwap(
                            child: Icon(
                              _selectionMode
                                  ? Icons.close_rounded
                                  : Icons.checklist_rounded,
                              key: ValueKey(_selectionMode),
                              size: MeowoIconSize.md,
                              color: _selectionMode ? scheme.primary : null,
                            ),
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
        final loadingInitial =
            !memoController.initialized && memoController.loadingInitial;
        final mainFeedContent = loadingInitial
            ? const SizedBox.expand()
            : memos.isEmpty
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
                reverse: true,
                padding: EdgeInsets.fromLTRB(
                  hPad,
                  listTopPad,
                  hPad,
                  listBottomPad,
                ),
                itemCount: entries.length + (memoController.hasMore ? 1 : 0),
                itemBuilder: (context, rawIndex) {
                  if (memoController.hasMore && rawIndex == entries.length) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Center(
                        child: TextButton.icon(
                          key: const ValueKey('memo-load-earlier'),
                          onPressed: memoController.loadingMore
                              ? null
                              : () => unawaited(
                                  _guard(() => memoController.loadMoreOlder()),
                                ),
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
                  final index = entries.length - 1 - rawIndex;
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
                      showPlainSnackBar(context, l10n.copied);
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
                              memoCountText(l10n, memoController.total),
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
                          icon: MeowoIconSwap(
                            child: Icon(
                              _selectionMode
                                  ? Icons.close_rounded
                                  : Icons.checklist_rounded,
                              key: ValueKey(_selectionMode),
                              size: MeowoIconSize.md,
                              color: _selectionMode ? scheme.primary : null,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      if (widget.showWideSidebar) ...[
                        _buildPinFilterSwitch(context),
                        const SizedBox(width: 10),
                      ],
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
                                        subheaderRow!,
                                        selectionHeaderWidget,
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
                              child: MeowoBottomScrim(
                                color: pageColor,
                                height:
                                    _portraitBottomBarHeight +
                                    widget.bottomContentInset +
                                    20.0,
                              ),
                            ),
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: widget.bottomContentInset,
                              child: MeowoHeightReporter(
                                onHeightChanged: (h) {
                                  if (!mounted) return;
                                  final prevStable = math.max(
                                    _portraitComposerHeight,
                                    _portraitBottomBarHeight,
                                  );
                                  if (!_selectionMode &&
                                      (h - _portraitComposerHeight).abs() >
                                          0.5) {
                                    _portraitComposerHeight = h;
                                  }
                                  if ((h - _portraitBottomBarHeight).abs() <=
                                      0.5) {
                                    return;
                                  }
                                  final nextStable = math.max(
                                    _portraitComposerHeight,
                                    h,
                                  );
                                  final wasNearBottom =
                                      _scroll.hasClients &&
                                      (_scroll.position.maxScrollExtent -
                                              _scroll.position.pixels) <=
                                          64.0;
                                  setState(() => _portraitBottomBarHeight = h);
                                  if (wasNearBottom &&
                                      !_selectionMode &&
                                      (nextStable - prevStable).abs() > 0.5) {
                                    WidgetsBinding.instance
                                        .addPostFrameCallback(
                                          (_) => _scrollToBottom(jump: true),
                                        );
                                  }
                                },
                                child: _buildAnimatedBottomBar(
                                  context,
                                  selectedMemos: selectedMemos,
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
                _buildAnimatedBottomBar(
                  context,
                  selectedMemos: selectedMemos,
                  wide: wide,
                ),
            ],
          ),
        );
      },
    );
  }
}
