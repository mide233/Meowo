import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/errors.dart';
import '../../core/models.dart';
import '../../data/export_models.dart';
import '../../l10n/count_text.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../ui/error_feedback.dart';
import '../../ui/input_dialog.dart';
import 'editor_controller.dart';
import 'reader_sheets.dart';
import 'reader_ui.dart';
import 'study_dialogs.dart';

class LayersPanel extends StatelessWidget {
  const LayersPanel({super.key, required this.controller, this.onClose});

  final EditorController controller;
  final VoidCallback? onClose;

  Future<void> _rename(BuildContext context, PageLayer layer) async {
    final l10n = context.l10n;
    final pageId = controller.page?.id;
    final result = await showTextInputDialog(
      context,
      title: l10n.layerRename,
      initialValue: layer.name,
      labelText: l10n.layerNameHint,
      hintText: l10n.layerDefault(layer.index + 1),
      maxLength: 60,
    );
    if (result == null || controller.isDisposed || controller.page?.id != pageId) {
      return;
    }
    controller.renameLayer(layer.id, result);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final l10n = context.l10n;
        final scheme = Theme.of(context).colorScheme;
        final page = controller.page;
        final layers = page?.layers ?? const <PageLayer>[];
        final ordered = layers.reversed.toList();
        return Material(
          color: scheme.surface,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Row(
                  children: [
                    Icon(Icons.layers_outlined, size: 20, color: scheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(l10n.layers, style: Theme.of(context).textTheme.titleMedium),
                    ),
                    IconButton(
                      key: const ValueKey('layer-add'),
                      tooltip: l10n.layerAdd,
                      onPressed: controller.readOnly ? null : controller.addLayer,
                      icon: const Icon(Icons.add),
                    ),
                    if (onClose != null)
                      IconButton(tooltip: l10n.close, onPressed: onClose, icon: const Icon(Icons.close)),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemCount: ordered.length,
                  itemBuilder: (context, index) {
                    final layer = ordered[index];
                    final active = layer.id == controller.activeLayerId;
                    final canMoveUp = index > 0;
                    final canMoveDown = index < ordered.length - 1;
                    final canDelete = ordered.length > 1;
                    final displayName = layer.name.isEmpty
                        ? l10n.layerDefault(layer.index + 1)
                        : layer.name;
                    return Container(
                      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: active ? scheme.secondaryContainer.withValues(alpha: 0.65) : null,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: layer.visible ? l10n.layerHide : l10n.layerShow,
                                onPressed: controller.readOnly
                                    ? null
                                    : () => controller.setLayerVisibility(layer.id, !layer.visible),
                                icon: Icon(
                                  layer.visible ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                                  size: 19,
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: layer.locked ? l10n.layerUnlock : l10n.layerLock,
                                onPressed: controller.readOnly
                                    ? null
                                    : () => controller.setLayerLocked(layer.id, !layer.locked),
                                icon: Icon(
                                  layer.locked ? Icons.lock_outline : Icons.lock_open_outlined,
                                  size: 18,
                                ),
                              ),
                              Expanded(
                                child: Semantics(
                                  button: true,
                                  selected: active,
                                  label: displayName,
                                  child: InkWell(
                                    onTap: () => controller.selectLayer(layer.id),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 8),
                                      child: ExcludeSemantics(
                                        child: Text(
                                          displayName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                                            color: layer.visible ? null : scheme.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (!controller.readOnly)
                                PopupMenuButton<String>(
                                  tooltip: l10n.more,
                                  padding: EdgeInsets.zero,
                                  onSelected: (value) {
                                    switch (value) {
                                      case 'rename':
                                        _rename(context, layer);
                                      case 'up':
                                        controller.moveLayer(layer.id, 1);
                                      case 'down':
                                        controller.moveLayer(layer.id, -1);
                                      case 'delete':
                                        controller.deleteLayer(layer.id);
                                    }
                                  },
                                  itemBuilder: (context) => [
                                    PopupMenuItem(value: 'rename', child: Text(l10n.layerRename)),
                                    PopupMenuItem(
                                      value: 'up',
                                      enabled: canMoveUp,
                                      child: Text(l10n.layerMoveUp),
                                    ),
                                    PopupMenuItem(
                                      value: 'down',
                                      enabled: canMoveDown,
                                      child: Text(l10n.layerMoveDown),
                                    ),
                                    const PopupMenuDivider(),
                                    PopupMenuItem(
                                      value: 'delete',
                                      enabled: canDelete,
                                      child: Text(l10n.layerDelete),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                          if (active)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                              child: _LayerOpacitySlider(controller: controller, layer: layer),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _LayerOpacitySlider extends StatefulWidget {
  const _LayerOpacitySlider({required this.controller, required this.layer});
  final EditorController controller;
  final PageLayer layer;

  @override
  State<_LayerOpacitySlider> createState() => _LayerOpacitySliderState();
}

class _LayerOpacitySliderState extends State<_LayerOpacitySlider> {
  late double _value = widget.layer.opacity;
  bool _dragging = false;

  @override
  void didUpdateWidget(covariant _LayerOpacitySlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.layer.id != widget.layer.id) {
      _dragging = false;
      _value = widget.layer.opacity;
    } else if (!_dragging && oldWidget.layer.opacity != widget.layer.opacity) {
      _value = widget.layer.opacity;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Row(
      children: [
        const Icon(Icons.opacity, size: 15),
        Expanded(
          child: Semantics(
            label: l10n.layerOpacity,
            child: Slider(
              value: _value.clamp(0.0, 1.0),
              min: 0.05,
              max: 1,
              semanticFormatterCallback: (value) => '${(value * 100).round()}%',
              onChanged: widget.controller.readOnly
                  ? null
                  : (value) => setState(() {
                      _dragging = true;
                      _value = value;
                    }),
              onChangeEnd: (value) {
                setState(() {
                  _dragging = false;
                  _value = value;
                });
                widget.controller.setLayerOpacity(widget.layer.id, value);
              },
            ),
          ),
        ),
        SizedBox(
          width: 48,
          child: Text(
            '${(_value * 100).round()}%',
            textAlign: TextAlign.right,
            maxLines: 1,
            style: const TextStyle(fontSize: 11),
          ),
        ),
      ],
    );
  }
}

class PagePickerSheet extends StatefulWidget {
  const PagePickerSheet({super.key, required this.controller});

  final EditorController controller;

  @override
  State<PagePickerSheet> createState() => _PagePickerSheetState();
}

class _PagePickerSheetState extends State<PagePickerSheet> {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _jumpController = TextEditingController();
  final GlobalKey _gridKey = GlobalKey();
  final Map<String, GlobalKey> _tileKeys = {};
  String _filter = 'all';
  String? _jumpError;
  String? _errorText;
  Timer? _autoScrollTimer;
  double _autoScrollVelocity = 0;
  bool _scrolledToCurrent = false;
  bool _disposed = false;

  EditorController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _scheduleReaderInfoLoad();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
  }

  @override
  void didUpdateWidget(covariant PagePickerSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _scheduleReaderInfoLoad();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _stopAutoScroll();
    _scrollController.dispose();
    _jumpController.dispose();
    super.dispose();
  }

  void _scheduleReaderInfoLoad() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _disposed) return;
      maybeAutoLoadReaderInfo(widget.controller);
    });
  }

  void _scrollToCurrent([int attempt = 0]) {
    if (!mounted || _scrolledToCurrent) return;
    final currentId = controller.page?.id;
    if (currentId == null) return;
    final pages = controller.pages;
    var filteredIndex = -1;
    var filteredCount = 0;
    for (var i = 0; i < pages.length; i++) {
      if (!_matchesFilter(pages[i])) continue;
      if (pages[i].id == currentId) filteredIndex = filteredCount;
      filteredCount++;
    }
    if (filteredIndex < 0) return;
    final targetContext = _tileKeys[currentId]?.currentContext;
    if (targetContext != null) {
      _scrolledToCurrent = true;
      unawaited(
        Scrollable.ensureVisible(
          targetContext,
          alignment: 0.5,
          duration: const Duration(milliseconds: 1),
        ),
      );
      return;
    }
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !_scrollController.hasClients || box.size.width <= 0) {
      if (attempt < 6) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent(attempt + 1));
      }
      return;
    }
    final width = box.size.width;
    final columns = width < 420
        ? 2
        : width < 700
        ? 3
        : 4;
    const padding = 14.0;
    const spacing = 12.0;
    final cellWidth = (width - padding * 2 - spacing * (columns - 1)) / columns;
    final cellHeight = cellWidth / 0.68;
    final row = filteredIndex ~/ columns;
    final target = padding +
        row * (cellHeight + spacing) +
        cellHeight / 2 -
        box.size.height / 2;
    final max = _scrollController.position.maxScrollExtent;
    _scrollController.jumpTo(target.clamp(0.0, max).toDouble());
    _scrolledToCurrent = true;
  }

  GlobalKey _tileKeyFor(String pageId) => _tileKeys.putIfAbsent(pageId, GlobalKey.new);

  bool _matchesFilter(PageSummary page) {
    return switch (_filter) {
      'notes' => page.isNotePage,
      'annotated' => page.annotationCount > 0,
      'bookmarked' => controller.isPageBookmarked(page.id),
      _ => true,
    };
  }

  String _emptyFilterText(AppLocalizations l10n) {
    return switch (_filter) {
      'notes' => l10n.filterEmptyNotes,
      'annotated' => l10n.filterEmptyAnnotated,
      'bookmarked' => l10n.filterEmptyBookmarked,
      _ => l10n.noDocuments,
    };
  }

  void _submitJump() {
    final total = controller.pages.length;
    final value = int.tryParse(_jumpController.text.trim());
    if (value == null || value < 1 || value > total) {
      setState(() => _jumpError = context.l10n.pageJumpInvalid(total));
      return;
    }
    setState(() => _jumpError = null);
    Navigator.of(context).pop(value - 1);
  }

  Future<bool> _ensureCurrent(int index) async {
    if (index < 0 || index >= controller.pages.length) {
      if (mounted) setState(() => _errorText = context.l10n.errorGeneric);
      return false;
    }
    final expectedId = controller.pages[index].id;
    if (controller.pageIndex == index && controller.page?.id == expectedId) {
      return true;
    }
    final navigated = await controller.goToPage(index);
    if (!mounted) return false;
    final ok = navigated &&
        controller.pageIndex == index &&
        controller.page?.id == expectedId;
    if (!ok) {
      setState(() {
        _errorText = controller.saveStatus == SaveStatus.failed
            ? context.l10n.saveFailedBody
            : context.l10n.errorGeneric;
      });
    }
    return ok;
  }

  Future<void> _insertNotePage() async {
    if (controller.readOnly) return;
    final choice = await showInsertNotePageDialog(
      context,
      initialBackground: controller.meta.isBook
          ? PageBackground.blank
          : controller.meta.paper.background,
    );
    if (choice == null || !mounted) return;
    setState(() => _errorText = null);
    if (choice.placement == 'end') {
      final last = controller.pages.length - 1;
      if (!await _ensureCurrent(last)) return;
    }
    final ok = controller.addPageAfterCurrent(background: choice.background);
    if (!mounted) return;
    if (!ok) {
      setState(() => _errorText = context.l10n.insertPageFailed);
      return;
    }
    Navigator.of(context).pop();
  }

  void _applyReorder(int from, int to) {
    if (from == to) return;
    if (!controller.canReorderPage(from)) {
      setState(() => _errorText = context.l10n.pageReorderFailed);
      return;
    }
    final ok = controller.reorderPage(from, to);
    if (!mounted) return;
    setState(() {
      _errorText = ok ? null : context.l10n.pageReorderFailed;
    });
  }

  void _onDragStarted() {
    _stopAutoScroll();
    _autoScrollTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      _tickAutoScroll();
    });
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) {
      _autoScrollVelocity = 0;
      return;
    }
    final local = box.globalToLocal(details.globalPosition);
    const edge = 64.0;
    final height = box.size.height;
    if (local.dy < edge) {
      _autoScrollVelocity = -(((edge - local.dy) / edge).clamp(0.15, 1.0) * 14.0);
    } else if (local.dy > height - edge) {
      _autoScrollVelocity =
          (((local.dy - (height - edge)) / edge).clamp(0.15, 1.0) * 14.0);
    } else {
      _autoScrollVelocity = 0;
    }
  }

  void _tickAutoScroll() {
    if (!_scrollController.hasClients || _autoScrollVelocity == 0) return;
    final position = _scrollController.position;
    if (position.maxScrollExtent <= 0) return;
    final next = (_scrollController.offset + _autoScrollVelocity)
        .clamp(0.0, position.maxScrollExtent)
        .toDouble();
    if (next != _scrollController.offset) _scrollController.jumpTo(next);
  }

  void _stopAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    _autoScrollVelocity = 0;
  }

  Future<void> _editBookmarkLabel(PageSummary page) async {
    final existing = controller.bookmarks
        .where((entry) => entry.pageId == page.id)
        .firstOrNull;
    final label = await showBookmarkLabelDialog(
      context,
      initialValue: existing?.label ?? '',
    );
    if (label == null || !mounted) return;
    final code = controller.setBookmarkLabel(page.id, label);
    if (!mounted) return;
    setState(() {
      _errorText = code == null ? null : errorCodeText(context.l10n, code);
    });
  }

  Future<void> _confirmDeletePage(PageSummary page, int index) async {
    if (controller.readOnly) return;
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.deletePage),
        content: Text(l10n.deletePageBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('page-delete-confirm'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (index < 0 ||
        index >= controller.pages.length ||
        controller.pages[index].id != page.id) {
      setState(() => _errorText = context.l10n.errorGeneric);
      return;
    }
    if (!await _ensureCurrent(index)) return;
    if (!mounted) return;
    if (controller.page?.id != page.id) {
      setState(() => _errorText = context.l10n.errorGeneric);
      return;
    }
    final ok = controller.deleteCurrentPage();
    if (!mounted) return;
    if (!ok) {
      setState(() => _errorText = context.l10n.errorGeneric);
    }
  }

  Future<void> _runPageAction(String action, PageSummary page, int index) async {
    setState(() => _errorText = null);
    switch (action) {
      case 'bookmark':
        final code = controller.toggleBookmark(page.id);
        if (!mounted) return;
        if (code != null) {
          setState(() => _errorText = errorCodeText(context.l10n, code));
        }
      case 'editBookmark':
        await _editBookmarkLabel(page);
      case 'background':
        if (index < 0 ||
            index >= controller.pages.length ||
            controller.pages[index].id != page.id) {
          setState(() => _errorText = context.l10n.errorGeneric);
          return;
        }
        if (!await _ensureCurrent(index)) return;
        if (!mounted || controller.page?.id != page.id) {
          if (mounted) setState(() => _errorText = context.l10n.errorGeneric);
          return;
        }
        final initial =
            controller.page?.background ?? page.background;
        final result = await showPageBackgroundDialog(
          context,
          initial: initial,
        );
        if (result == null ||
            !mounted ||
            controller.isDisposed ||
            controller.page?.id != page.id ||
            !controller.canChangePageBackground) {
          return;
        }
        if (controller.setPageBackground(result)) {
          setState(() => _errorText = null);
        }
      case 'insert':
        if (index < 0 ||
            index >= controller.pages.length ||
            controller.pages[index].id != page.id) {
          setState(() => _errorText = context.l10n.errorGeneric);
          return;
        }
        if (!await _ensureCurrent(index)) return;
        if (!mounted || controller.page?.id != page.id) {
          if (mounted) setState(() => _errorText = context.l10n.errorGeneric);
          return;
        }
        final ok = controller.addPageAfterCurrent();
        if (!mounted) return;
        if (ok) {
          Navigator.of(context).pop();
        } else {
          setState(() => _errorText = context.l10n.insertPageFailed);
        }
      case 'duplicate':
        if (index < 0 ||
            index >= controller.pages.length ||
            controller.pages[index].id != page.id) {
          setState(() => _errorText = context.l10n.errorGeneric);
          return;
        }
        if (!await _ensureCurrent(index)) return;
        if (!mounted || controller.page?.id != page.id) {
          if (mounted) setState(() => _errorText = context.l10n.errorGeneric);
          return;
        }
        final ok = controller.duplicateCurrentPage();
        if (!mounted) return;
        if (!ok) {
          setState(() => _errorText = context.l10n.errorGeneric);
        }
      case 'delete':
        await _confirmDeletePage(page, index);
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final bottomInset = media.viewInsets.bottom;
    final available = (media.size.height - bottomInset - media.padding.top)
        .clamp(220.0, media.size.height)
        .toDouble();
    final sheetHeight = available * 0.86;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SafeArea(
        top: false,
        child: SizedBox(
          key: const ValueKey('page-picker-sheet'),
          height: sheetHeight,
          child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final l10n = context.l10n;
              final scheme = Theme.of(context).colorScheme;
              final pages = controller.pages;
              final entries = <({int index, PageSummary page})>[];
              for (var i = 0; i < pages.length; i++) {
                if (_matchesFilter(pages[i])) {
                  entries.add((index: i, page: pages[i]));
                }
              }
              if (!_scrolledToCurrent) {
                WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
              }
              final header = _buildHeader(context, l10n, scheme, pages);
              return Column(
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: sheetHeight * 0.55),
                    child: SingleChildScrollView(child: header),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: entries.isEmpty
                        ? Center(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.filter_alt_off_outlined, size: 40, color: scheme.outline),
                                  const SizedBox(height: 10),
                                  Text(
                                    _emptyFilterText(l10n),
                                    key: const ValueKey('page-picker-empty'),
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                          )
                        : LayoutBuilder(
                            builder: (context, constraints) {
                              final width = constraints.maxWidth;
                              final columns = width < 420
                                  ? 2
                                  : width < 700
                                  ? 3
                                  : 4;
                              return GridView.builder(
                                key: _gridKey,
                                controller: _scrollController,
                                padding: const EdgeInsets.all(14),
                                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: columns,
                                  mainAxisSpacing: 12,
                                  crossAxisSpacing: 12,
                                  childAspectRatio: 0.68,
                                ),
                                itemCount: entries.length + (controller.readOnly ? 0 : 1),
                                itemBuilder: (context, gridIndex) {
                                  if (gridIndex >= entries.length) {
                                    final lastIndex = pages.length - 1;
                                    return DragTarget<int>(
                                      key: const ValueKey('page-drop-end'),
                                      onWillAcceptWithDetails: (details) =>
                                          !controller.readOnly &&
                                          details.data != lastIndex &&
                                          controller.canReorderPage(details.data),
                                      onAcceptWithDetails: (details) =>
                                          _applyReorder(details.data, lastIndex),
                                      builder: (context, candidates, rejects) {
                                        final active = candidates.isNotEmpty;
                                        return Container(
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(14),
                                            color: active
                                                ? scheme.secondaryContainer
                                                : scheme.surfaceContainerLow,
                                            border: Border.all(
                                              color: active
                                                  ? scheme.primary
                                                  : scheme.outlineVariant,
                                              width: active ? 2 : 1,
                                            ),
                                          ),
                                          child: Column(
                                            mainAxisAlignment: MainAxisAlignment.center,
                                            children: [
                                              Icon(Icons.move_down, color: scheme.onSurfaceVariant),
                                              const SizedBox(height: 4),
                                              Text(
                                                l10n.moveToEnd,
                                                textAlign: TextAlign.center,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: scheme.onSurfaceVariant,
                                                ),
                                              ),
                                            ],
                                          ),
                                        );
                                      },
                                    );
                                  }
                                  final entry = entries[gridIndex];
                                  final summary = entry.page;
                                  final canReorder = controller.canReorderPage(entry.index);
                                  final selected = summary.id == controller.page?.id;
                                  Widget tile = _PageTile(
                                    key: _tileKeyFor(summary.id),
                                    controller: controller,
                                    summary: summary,
                                    displayIndex: entry.index,
                                    totalPages: pages.length,
                                    selected: selected,
                                    bookmarked: controller.isPageBookmarked(summary.id),
                                    onTap: () => Navigator.of(context).pop(entry.index),
                                    onAction: (action) => _runPageAction(action, summary, entry.index),
                                  );
                                  Widget keyedTile = KeyedSubtree(
                                    key: ValueKey(summary.id),
                                    child: tile,
                                  );
                                  if (canReorder) {
                                    keyedTile = LongPressDraggable<int>(
                                      data: entry.index,
                                      dragAnchorStrategy: pointerDragAnchorStrategy,
                                      feedback: Material(
                                        elevation: 6,
                                        borderRadius: BorderRadius.circular(14),
                                        child: SizedBox(
                                          width: 140,
                                          height: 170,
                                          child: Center(
                                            child: Text(
                                              controller.pageLabelOrNumber(
                                                entry.index,
                                              ),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              textAlign: TextAlign.center,
                                              style: const TextStyle(
                                                fontSize: 24,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      childWhenDragging: Opacity(opacity: 0.35, child: keyedTile),
                                      onDragStarted: _onDragStarted,
                                      onDragUpdate: _onDragUpdate,
                                      onDragEnd: (_) => _stopAutoScroll(),
                                      onDragCompleted: _stopAutoScroll,
                                      child: keyedTile,
                                    );
                                  }
                                  return DragTarget<int>(
                                    onWillAcceptWithDetails: (details) =>
                                        !controller.readOnly &&
                                        details.data != entry.index &&
                                        controller.canReorderPage(details.data),
                                    onAcceptWithDetails: (details) =>
                                        _applyReorder(details.data, entry.index),
                                    builder: (context, candidates, rejects) {
                                      final active = candidates.isNotEmpty;
                                      return AnimatedContainer(
                                        duration: const Duration(milliseconds: 120),
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(16),
                                          border: Border.all(
                                            color: active
                                                ? scheme.primary
                                                : Colors.transparent,
                                            width: 2,
                                          ),
                                        ),
                                        child: keyedTile,
                                      );
                                    },
                                  );
                                },
                              );
                            },
                          ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
    List<PageSummary> pages,
  ) {
    final book = controller.meta.book;
    final bookLine = controller.meta.isBook
        ? [
            controller.meta.title,
            if (book != null && book.author.trim().isNotEmpty) book.author.trim(),
          ].join(' · ')
        : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.pagePickerTitle,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (controller.meta.isBook)
                IconButton(
                  tooltip: l10n.bookSourceHint,
                  onPressed: () => showMessageDialog(context, l10n.bookSourceHint),
                  icon: const Icon(Icons.info_outline),
                ),
              IconButton(
                key: const ValueKey('page-picker-close'),
                tooltip: l10n.close,
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          Text(
            pageCountText(l10n, pages.length),
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
          ),
          if (bookLine != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                bookLine,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
              ),
            ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('page-jump-field'),
                  controller: _jumpController,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  textInputAction: TextInputAction.go,
                  onChanged: (_) {
                    if (_jumpError != null) setState(() => _jumpError = null);
                  },
                  onSubmitted: (_) => _submitJump(),
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: l10n.jumpToPage,
                    hintText: l10n.jumpToPageHint(pages.length),
                    errorText: _jumpError,
                    errorMaxLines: 3,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: FilledButton(
                  key: const ValueKey('page-jump-go'),
                  onPressed: _submitJump,
                  child: Text(l10n.go),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final item in [
                  ('all', l10n.filterAllPages),
                  ('notes', l10n.filterNotePages),
                  ('annotated', l10n.filterAnnotated),
                  ('bookmarked', l10n.filterBookmarked),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      key: ValueKey('page-filter-${item.$1}'),
                      label: Text(item.$2),
                      selected: _filter == item.$1,
                      onSelected: (_) => setState(() {
                        _filter = item.$1;
                        _errorText = null;
                      }),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const ValueKey('page-picker-add-note'),
              onPressed: controller.readOnly ? null : _insertNotePage,
              icon: const Icon(Icons.note_add_outlined, size: 18),
              label: Text(l10n.addNotePage),
            ),
          ),
          if (_errorText != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _errorText!,
                key: const ValueKey('page-picker-error'),
                style: TextStyle(color: scheme.error, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}

String _pageTileSemanticLabel(
  AppLocalizations l10n,
  String pageToken,
  int displayIndex,
  int totalPages,
  String annotations,
) {
  final numericLabel = l10n.pageTileSemantic(
    displayIndex + 1,
    totalPages,
    annotations,
  );
  if (pageToken == '${displayIndex + 1}') return numericLabel;
  final numericPrefix = l10n.readingProgressFormat(
    displayIndex + 1,
    totalPages,
  );
  final tokenPrefix = l10n.readingProgressFormat(pageToken, totalPages);
  if (numericLabel.startsWith(numericPrefix)) {
    return '$tokenPrefix${numericLabel.substring(numericPrefix.length)}';
  }
  return '$tokenPrefix, $annotations';
}

class _PageTile extends StatefulWidget {
  const _PageTile({
    super.key,
    required this.controller,
    required this.summary,
    required this.displayIndex,
    required this.totalPages,
    required this.selected,
    required this.bookmarked,
    required this.onTap,
    required this.onAction,
  });

  final EditorController controller;
  final PageSummary summary;
  final int displayIndex;
  final int totalPages;
  final bool selected;
  final bool bookmarked;
  final VoidCallback onTap;
  final ValueChanged<String> onAction;

  @override
  State<_PageTile> createState() => _PageTileState();
}

class _PageTileState extends State<_PageTile> {
  late Future<Uint8List?> _future = widget.controller.thumbnailFor(widget.summary);

  @override
  void didUpdateWidget(covariant _PageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldSummary = oldWidget.summary;
    final summary = widget.summary;
    if (oldWidget.controller != widget.controller ||
        oldSummary.id != summary.id ||
        oldSummary.background != summary.background ||
        oldSummary.width != summary.width ||
        oldSummary.height != summary.height ||
        oldSummary.hasBody != summary.hasBody ||
        oldSummary.annotationCount != summary.annotationCount ||
        oldSummary.isNotePage != summary.isNotePage ||
        oldSummary.sourceIndex != summary.sourceIndex ||
        oldSummary.sourceAssetId != summary.sourceAssetId) {
      _future = widget.controller.thumbnailFor(summary);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final summary = widget.summary;
    final label = summary.isNotePage && widget.controller.meta.isBook
        ? l10n.notePageLabel
        : (widget.controller.meta.isBook ? l10n.sourcePageLabel : null);
    final pageToken = widget.controller.pageLabelOrNumber(widget.displayIndex);
    final annotations = annotationCountText(l10n, summary.annotationCount);
    final semanticLabel = [
      _pageTileSemanticLabel(
        l10n,
        pageToken,
        widget.displayIndex,
        widget.totalPages,
        annotations,
      ),
      if (widget.bookmarked) l10n.bookmarkMarker,
    ].join(' · ');
    final canWrite = !widget.controller.readOnly;
    return Semantics(
      button: true,
      selected: widget.selected,
      label: semanticLabel,
      child: Material(
        color: scheme.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: widget.selected ? scheme.primary : scheme.outlineVariant,
            width: widget.selected ? 2 : 1,
          ),
        ),
        child: InkWell(
          onTap: widget.onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Container(
                        color: scheme.surfaceContainerLowest,
                        padding: const EdgeInsets.all(8),
                        child: FutureBuilder<Uint8List?>(
                          future: _future,
                          builder: (context, snapshot) {
                            if (snapshot.hasData && snapshot.data != null) {
                              return Center(
                                child: Image.memory(
                                  snapshot.data!,
                                  fit: BoxFit.contain,
                                  filterQuality: FilterQuality.medium,
                                  gaplessPlayback: true,
                                ),
                              );
                            }
                            return Center(
                              child: Icon(
                                summary.hasBody ? Icons.notes : Icons.description_outlined,
                                color: scheme.outline,
                                size: 30,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    if (widget.bookmarked)
                      Positioned(
                        top: 4,
                        right: 4,
                        child: Container(
                          key: ValueKey('page-bookmark-${summary.id}'),
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: scheme.surface.withValues(alpha: 0.9),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(Icons.bookmark, size: 15, color: scheme.primary),
                        ),
                      ),
                    Positioned(
                      left: 4,
                      bottom: 4,
                      child: Container(
                        key: ValueKey('page-annotations-${summary.id}'),
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                        decoration: BoxDecoration(
                          color: scheme.surface.withValues(alpha: 0.9),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: scheme.outlineVariant),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.edit_note, size: 12, color: scheme.onSurfaceVariant),
                            const SizedBox(width: 2),
                            Text(
                              '${summary.annotationCount}',
                              style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 2, 4),
                child: Row(
                  children: [
                    if (label != null) ...[
                      Flexible(
                        flex: 2,
                        child: ExcludeSemantics(
                          child: Text(
                            pageToken,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: ExcludeSemantics(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ),
                    ] else
                      Expanded(
                        child: ExcludeSemantics(
                          child: Text(
                            pageToken,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    if (canWrite)
                      PopupMenuButton<String>(
                        key: ValueKey('page-actions-${summary.id}'),
                        tooltip: l10n.pageActions,
                        padding: EdgeInsets.zero,
                        iconSize: 18,
                        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                        onSelected: widget.onAction,
                        itemBuilder: (context) {
                          final isBook = widget.controller.meta.isBook;
                          final isNote = summary.isNotePage;
                          final bookmarked = widget.bookmarked;
                          return [
                            if (isBook) ...[
                              PopupMenuItem(
                                value: 'bookmark',
                                child: Text(
                                  bookmarked
                                      ? l10n.readerBookmarkRemove
                                      : l10n.readerBookmarkAdd,
                                ),
                              ),
                              if (bookmarked)
                                PopupMenuItem(
                                  value: 'editBookmark',
                                  child: Text(l10n.bookmarkEditLabel),
                                ),
                              const PopupMenuDivider(),
                            ],
                            PopupMenuItem(
                              value: 'insert',
                              child: Text(l10n.addNotePage),
                            ),
                            PopupMenuItem(
                              value: 'background',
                              enabled: !isBook || isNote,
                              child: Text(l10n.pageBackground),
                            ),
                            PopupMenuItem(
                              value: 'duplicate',
                              enabled: !isBook || isNote,
                              child: Text(l10n.duplicatePage),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              enabled: widget.totalPages > 1 && (!isBook || isNote),
                              child: Text(l10n.deletePage),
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

class AttachmentsSheet extends StatefulWidget {
  const AttachmentsSheet({super.key, required this.controller, required this.onAdd});

  final EditorController controller;
  final Future<void> Function() onAdd;

  @override
  State<AttachmentsSheet> createState() => _AttachmentsSheetState();
}

class _AttachmentsSheetState extends State<AttachmentsSheet> {
  List<AssetInfo>? _assets;
  Object? _error;
  bool _busy = false;
  bool _loading = true;
  int _reloadGeneration = 0;
  final Set<String> _openingIds = {};

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _reloadGeneration++;
    super.dispose();
  }

  bool _isControllerCurrent(EditorController controller, String documentId) {
    return mounted &&
        !controller.isDisposed &&
        identical(controller, widget.controller) &&
        controller.documentId == documentId;
  }

  bool _isCurrent(
    int generation,
    EditorController controller,
    String documentId,
  ) {
    return generation == _reloadGeneration &&
        _isControllerCurrent(controller, documentId);
  }

  MeowoException _saveFailedError() => MeowoException(
    'save_failed',
    'Unable to save the current document.',
  );

  Future<void> _reload() async {
    final controller = widget.controller;
    final documentId = controller.documentId;
    final generation = ++_reloadGeneration;
    if (!mounted || controller.isDisposed) return;
    setState(() {
      _error = null;
      _loading = true;
    });
    if (!controller.readOnly) {
      bool saved;
      try {
        saved = await controller.flush();
      } catch (error) {
        if (!_isCurrent(generation, controller, documentId)) return;
        setState(() {
          _loading = false;
          _error = error;
        });
        return;
      }
      if (!_isCurrent(generation, controller, documentId)) return;
      if (!saved) {
        setState(() {
          _loading = false;
          _error = _saveFailedError();
        });
        return;
      }
    }
    if (!_isCurrent(generation, controller, documentId)) return;
    try {
      final assets = await controller.repository.listAssetsAsync(documentId);
      if (!_isCurrent(generation, controller, documentId)) return;
      setState(() {
        _assets = assets;
        _loading = false;
      });
    } catch (error) {
      if (!_isCurrent(generation, controller, documentId)) return;
      setState(() {
        _loading = false;
        _error = error;
      });
    }
  }

  Future<void> _add() async {
    final controller = widget.controller;
    if (_busy || controller.readOnly || controller.isDisposed || !mounted) {
      return;
    }
    final documentId = controller.documentId;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onAdd();
      if (!_isControllerCurrent(controller, documentId)) return;
      await _reload();
    } catch (error) {
      if (!_isControllerCurrent(controller, documentId)) return;
      setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(AssetInfo asset) async {
    final controller = widget.controller;
    if (_busy || _openingIds.contains(asset.id) || controller.isDisposed) {
      return;
    }
    final documentId = controller.documentId;
    setState(() {
      _openingIds.add(asset.id);
      _error = null;
    });
    try {
      await controller.openAsset(asset.id, asset.name, mime: asset.mime);
    } catch (error) {
      if (!_isControllerCurrent(controller, documentId)) return;
      setState(() => _error = error);
    } finally {
      if (mounted) {
        setState(() => _openingIds.remove(asset.id));
      }
    }
  }

  Future<void> _delete(AssetInfo asset) async {
    final controller = widget.controller;
    if (controller.readOnly ||
        asset.referenced ||
        _busy ||
        _openingIds.contains(asset.id) ||
        controller.isDisposed) {
      return;
    }
    final documentId = controller.documentId;
    final assetId = asset.id;
    final assetName = asset.name;
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.delete),
        content: Text(assetName),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (!_isControllerCurrent(controller, documentId) ||
        controller.readOnly) {
      return;
    }
    AssetInfo? currentAsset;
    final currentAssets = _assets;
    if (currentAssets != null) {
      for (final candidate in currentAssets) {
        if (candidate.id == assetId) {
          currentAsset = candidate;
          break;
        }
      }
    }
    if (currentAsset == null ||
        currentAsset.referenced ||
        _busy ||
        _openingIds.contains(assetId)) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = await controller.flush();
      if (!_isControllerCurrent(controller, documentId)) return;
      if (!saved) {
        setState(() => _error = _saveFailedError());
        return;
      }
      await controller.repository.deleteAssetAsync(documentId, assetId);
      if (!_isControllerCurrent(controller, documentId)) return;
      setState(() {
        final assets = _assets;
        if (assets != null) {
          _assets = [
            for (final candidate in assets)
              if (candidate.id != assetId) candidate,
          ];
        }
      });
      if (!_isControllerCurrent(controller, documentId)) return;
      await _reload();
    } catch (error) {
      if (!_isControllerCurrent(controller, documentId)) return;
      setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final assets = _assets;
    final errorText = _error == null ? null : describeError(l10n, _error!);
    final errorState = Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 40, color: scheme.error),
            const SizedBox(height: 10),
            Text(errorText ?? l10n.errorGeneric, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _loading || _busy || widget.controller.isDisposed
                  ? null
                  : _reload,
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(l10n.retry),
            ),
          ],
        ),
      ),
    );
    Widget content;
    if (assets == null) {
      content = _error != null && !_loading
          ? errorState
          : const Center(child: CircularProgressIndicator());
    } else if (assets.isEmpty) {
      content = Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.attach_file, size: 52, color: scheme.outline),
              const SizedBox(height: 12),
              Text(l10n.attachmentsEmpty, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(
                l10n.attachmentsEmptyBody,
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    } else {
      content = ListView.separated(
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: assets.length,
        separatorBuilder: (_, _) => const Divider(height: 1, indent: 68),
        itemBuilder: (context, index) {
          final asset = assets[index];
          final icon = _iconFor(asset.mime, asset.name);
          final refPage = asset.references
              .map((ref) => ref.pageIndex)
              .whereType<int>()
              .map((page) => page + 1)
              .toSet()
              .join(', ');
          final subtitle = [
            formatBytes(asset.size),
            asset.referenced
                ? (refPage.isEmpty
                    ? l10n.attachmentReferenced
                    : '${l10n.attachmentReferenced} · ${l10n.attachmentRefPage(refPage)}')
                : l10n.attachmentUnreferenced,
          ].join(' · ');
          final opening = _openingIds.contains(asset.id);
          final disposed = widget.controller.isDisposed;
          final rowDisabled = _busy || opening || disposed;
          final deleteDisabled =
              widget.controller.readOnly ||
              asset.referenced ||
              _busy ||
              opening ||
              disposed;
          return ListTile(
            key: ValueKey('attachment-${asset.id}'),
            leading: Icon(icon, color: scheme.primary),
            title: Text(asset.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: rowDisabled ? null : () => _open(asset),
            trailing: widget.controller.readOnly
                ? null
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (opening)
                        const Padding(
                          padding: EdgeInsets.only(right: 4),
                          child: SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      IconButton(
                        key: ValueKey('attachment-delete-${asset.id}'),
                        tooltip: asset.referenced
                            ? l10n.attachmentDeleteBlocked
                            : l10n.delete,
                        onPressed: deleteDisabled ? null : () => _delete(asset),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
          );
        },
      );
    }
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.68,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
              child: Row(
                children: [
                  Icon(Icons.attach_file, color: scheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(l10n.attachments, style: Theme.of(context).textTheme.titleLarge),
                  ),
                  FilledButton.icon(
                    key: const ValueKey('attachment-add'),
                    onPressed:
                        _busy ||
                            widget.controller.readOnly ||
                            widget.controller.isDisposed
                        ? null
                        : _add,
                    icon: const Icon(Icons.add, size: 18),
                    label: Text(l10n.attachmentAdd),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            if (errorText != null && assets != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(errorText, style: TextStyle(color: scheme.error)),
                    ),
                    TextButton(
                      onPressed: _loading || _busy || widget.controller.isDisposed
                          ? null
                          : _reload,
                      child: Text(l10n.retry),
                    ),
                  ],
                ),
              ),
            Expanded(child: content),
          ],
        ),
      ),
    );
  }

  IconData _iconFor(String mime, String name) {
    final lower = name.toLowerCase();
    if (mime.startsWith('image/')) return Icons.image_outlined;
    if (mime == 'application/pdf' || lower.endsWith('.pdf')) return Icons.picture_as_pdf_outlined;
    if (mime.startsWith('text/')) return Icons.description_outlined;
    if (lower.endsWith('.zip')) return Icons.folder_zip_outlined;
    return Icons.insert_drive_file_outlined;
  }
}
