import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../l10n/count_text.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../ui/text_limits.dart';
import 'bookmarks_markdown.dart';
import 'editor_controller.dart';
import 'reader_ui.dart';

double _sheetHeight(BuildContext context, {double fraction = 0.88}) {
  final media = MediaQuery.of(context);
  final available = (media.size.height - media.viewInsets.bottom - media.padding.top)
      .clamp(220.0, media.size.height)
      .toDouble();
  return available * fraction;
}

Widget _sheetHeader(
  BuildContext context, {
  required IconData icon,
  required String title,
  Key? titleKey,
}) {
  final l10n = context.l10n;
  final scheme = Theme.of(context).colorScheme;
  return Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
    child: Row(
      children: [
        Icon(icon, color: scheme.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            key: titleKey,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        IconButton(
          tooltip: l10n.close,
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close),
        ),
      ],
    ),
  );
}

Widget _centeredState({
  required IconData icon,
  required String title,
  required String body,
  Color? iconColor,
  Widget? action,
}) {
  return Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 44, color: iconColor),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          if (body.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              body,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13),
            ),
          ],
          if (action != null) ...[
            const SizedBox(height: 14),
            action,
          ],
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// In-book search
// ---------------------------------------------------------------------------

class BookSearchSheet extends StatefulWidget {
  const BookSearchSheet({
    super.key,
    required this.controller,
    this.storedTextSnackBottomMargin,
  });

  final EditorController controller;

  /// Optional margin resolver for the stored-text notice SnackBar. When null,
  /// a conservative estimate clears the reader bottom chrome and persistent
  /// search bar for the current text scale.
  final double Function()? storedTextSnackBottomMargin;

  @override
  State<BookSearchSheet> createState() => _BookSearchSheetState();
}

class _BookSearchSheetState extends State<BookSearchSheet> {
  late final TextEditingController _queryController;
  final FocusNode _focusNode = FocusNode();
  final ScrollController _resultsController = ScrollController();
  final Map<int, GlobalKey> _matchRowKeys = {};
  Timer? _debounce;
  String? _actionError;
  BookSearchResult? _rowKeysResult;
  bool _disposed = false;
  bool _searchScrollScheduled = false;
  bool _hasHandledScroll = false;
  Object? _handledScrollResult;
  int _handledScrollActive = -2;
  int _handledScrollGeneration = -1;

  EditorController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController(text: controller.bookSearchQuery);
    unawaited(controller.loadReaderInfo());
  }

  @override
  void didUpdateWidget(covariant BookSearchSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _matchRowKeys.clear();
      _rowKeysResult = null;
      _hasHandledScroll = false;
      _handledScrollResult = null;
      _handledScrollActive = -2;
      _handledScrollGeneration = -1;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    _queryController.dispose();
    _focusNode.dispose();
    _resultsController.dispose();
    super.dispose();
  }

  void _maybeScheduleSearchScroll() {
    final result = controller.bookSearchResult;
    final active = controller.activeSearchMatchIndex;
    final generation = controller.searchNavigationGeneration;
    final changed =
        !_hasHandledScroll ||
        !identical(result, _handledScrollResult) ||
        active != _handledScrollActive ||
        generation != _handledScrollGeneration;
    if (!changed || _searchScrollScheduled) return;
    _searchScrollScheduled = true;
    final scheduledController = controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _searchScrollScheduled = false;
      if (!mounted ||
          _disposed ||
          !identical(widget.controller, scheduledController)) {
        return;
      }
      _applySearchScroll(scheduledController);
    });
  }

  void _applySearchScroll(EditorController expectedController) {
    if (!mounted ||
        _disposed ||
        !identical(widget.controller, expectedController)) {
      return;
    }
    final result = controller.bookSearchResult;
    final active = controller.activeSearchMatchIndex;
    final generation = controller.searchNavigationGeneration;
    final previousResult = _handledScrollResult;
    final hadHandled = _hasHandledScroll;
    _handledScrollResult = result;
    _handledScrollActive = active;
    _handledScrollGeneration = generation;
    _hasHandledScroll = true;
    final resultChanged = !hadHandled || !identical(previousResult, result);
    final matches = result?.matches;
    if (matches == null || matches.isEmpty) return;
    if (active >= 0 && active < matches.length) {
      final rowContext = _matchRowKeys[active]?.currentContext;
      if (rowContext == null || !rowContext.mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          rowContext,
          alignment: 0.5,
          duration: Duration.zero,
        ),
      );
      return;
    }
    if (resultChanged && _resultsController.hasClients) {
      _resultsController.jumpTo(0);
    }
  }

  void _scheduleSearch(String value) {
    _debounce?.cancel();
    setState(() => _actionError = null);
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      unawaited(controller.searchInBook(''));
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      unawaited(controller.searchInBook(trimmed));
    });
  }

  void _submitNow() {
    _debounce?.cancel();
    final trimmed = _queryController.text.trim();
    setState(() => _actionError = null);
    unawaited(controller.searchInBook(trimmed));
  }

  void _clear() {
    _debounce?.cancel();
    _queryController.clear();
    setState(() => _actionError = null);
    controller.clearBookSearch();
    _focusNode.requestFocus();
  }

  Future<void> _openMatch(int index) async {
    setState(() => _actionError = null);
    final textOnly = controller.bookSearchResult?.textOnly ?? false;
    final navigated = await controller.goToSearchMatch(index);
    if (!mounted) return;
    if (navigated) {
      if (textOnly) {
        showReaderSnack(
          context,
          context.l10n.searchTextOnlyNotice,
          bottomMargin:
              widget.storedTextSnackBottomMargin?.call() ??
              readerSearchSnackBottomMarginEstimate(context),
        );
      }
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _actionError = controller.saveStatus == SaveStatus.failed
          ? context.l10n.saveFailedBody
          : context.l10n.errorGeneric;
    });
  }

  Future<void> _stepMatch({required bool forward}) async {
    setState(() => _actionError = null);
    final navigated = await controller.nextSearchMatch(forward: forward);
    if (!mounted || navigated) return;
    if (controller.bookSearchResult?.matches.isNotEmpty ?? false) {
      setState(() {
        _actionError = controller.saveStatus == SaveStatus.failed
            ? context.l10n.saveFailedBody
            : context.l10n.errorGeneric;
      });
    }
  }

  int _documentIndexForSource(int sourceIndex) {
    return controller.pages.indexWhere(
      (page) => !page.isNotePage && page.sourceIndex == sourceIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SafeArea(
        top: false,
        child: SizedBox(
          key: const ValueKey('book-search-sheet'),
          height: _sheetHeight(context, fraction: 0.92),
          child: Column(
            children: [
              _sheetHeader(
                context,
                icon: Icons.search,
                title: l10n.searchInBookTitle,
                titleKey: const ValueKey('book-search-title'),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: TextField(
                  key: const ValueKey('book-search-field'),
                  controller: _queryController,
                  focusNode: _focusNode,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  onChanged: _scheduleSearch,
                  onSubmitted: (_) => _submitNow(),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: l10n.searchFieldHint,
                    suffixIcon: _queryController.text.isEmpty
                        ? null
                        : IconButton(
                            key: const ValueKey('book-search-clear'),
                            tooltip: l10n.searchClear,
                            onPressed: _clear,
                            icon: const Icon(Icons.clear),
                          ),
                  ),
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) => _buildBody(context, l10n, scheme),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) {
    final status = controller.bookSearchStatus;
    final query = controller.bookSearchQuery;
    if (status == BookSearchStatus.idle && query.isEmpty) {
      return _centeredState(
        icon: Icons.search,
        iconColor: scheme.outline,
        title: l10n.searchInBookTitle,
        body: l10n.searchPrompt,
      );
    }
    if (status == BookSearchStatus.loading) {
      return Column(
        children: [
          const LinearProgressIndicator(),
          Expanded(
            child: _centeredState(
              icon: Icons.search,
              iconColor: scheme.outline,
              title: l10n.searchLoading,
              body: '',
            ),
          ),
        ],
      );
    }
    if (status == BookSearchStatus.error) {
      final code = controller.bookSearchError ?? '';
      if (code == 'vector_unavailable') {
        return _unavailableState(context, l10n, scheme, '');
      }
      return _centeredState(
        icon: Icons.error_outline,
        iconColor: scheme.error,
        title: errorCodeText(l10n, code),
        body: '',
        action: OutlinedButton.icon(
          key: const ValueKey('book-search-retry'),
          onPressed: _submitNow,
          icon: const Icon(Icons.refresh, size: 18),
          label: Text(l10n.retry),
        ),
      );
    }
    final result = controller.bookSearchResult;
    if (result == null || result.matches.isEmpty) {
      return _centeredState(
        icon: Icons.search_off,
        iconColor: scheme.outline,
        title: l10n.searchNoResults,
        body: l10n.searchNoResultsBody,
      );
    }

    final groups = <int, List<({int index, BookSearchMatch match})>>{};
    for (var i = 0; i < result.matches.length; i++) {
      final match = result.matches[i];
      groups.putIfAbsent(match.pageIndex, () => []).add((index: i, match: match));
    }
    final active = controller.activeSearchMatchIndex;
    if (!identical(result, _rowKeysResult)) {
      _rowKeysResult = result;
      _matchRowKeys.clear();
    }
    final rows = <Widget>[];
    for (final entry in groups.entries) {
      final sourceIndex = entry.key;
      final docIndex = _documentIndexForSource(sourceIndex);
      final page = docIndex >= 0 ? controller.pages[docIndex] : null;
      final pageToken = docIndex >= 0
          ? controller.pageLabelOrNumber(docIndex)
          : '${sourceIndex + 1}';
      final label = page?.isNotePage ?? false
          ? l10n.notePageLabel
          : l10n.sourcePageLabel;
      rows.add(
        Container(
          key: ValueKey('search-group-$sourceIndex'),
          width: double.infinity,
          color: scheme.surfaceContainerHigh,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Text(
            '${l10n.readingProgressFormat(pageToken, controller.pages.length)} · $label',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
      );
      for (final item in entry.value) {
        final match = item.match;
        final isActive = item.index == active;
        final rowKey = _matchRowKeys.putIfAbsent(
          item.index,
          () => GlobalKey(debugLabel: 'book-search-match-${item.index}'),
        );
        rows.add(
          KeyedSubtree(
            key: rowKey,
            child: Material(
              color: isActive ? scheme.secondaryContainer : Colors.transparent,
              child: InkWell(
                key: ValueKey('search-match-${item.index}'),
                onTap: () => _openMatch(item.index),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (isActive)
                        Padding(
                          padding: const EdgeInsets.only(right: 8, top: 2),
                          child: Icon(Icons.my_location, size: 16, color: scheme.primary),
                        ),
                      Expanded(
                        child: _highlightedSnippet(
                          context,
                          match.snippet,
                          query,
                          isActive ? scheme.onSecondaryContainer : scheme.onSurface,
                          scheme,
                        ),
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
    _maybeScheduleSearchScroll();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      searchMatchCountText(l10n, result.matches.length),
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    if (active >= 0)
                      Text(
                        l10n.searchMatchPosition(active + 1, result.matches.length),
                        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
              IconButton(
                key: const ValueKey('book-search-prev'),
                tooltip: l10n.previousMatch,
                onPressed: () => _stepMatch(forward: false),
                icon: const Icon(Icons.keyboard_arrow_up),
              ),
              IconButton(
                key: const ValueKey('book-search-next'),
                tooltip: l10n.nextMatch,
                onPressed: () => _stepMatch(forward: true),
                icon: const Icon(Icons.keyboard_arrow_down),
              ),
            ],
          ),
        ),
        if (result.textOnly)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                l10n.searchTextOnlyNotice,
                key: const ValueKey('book-search-text-only-notice'),
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
              ),
            ),
          ),
        if (result.truncated)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                l10n.searchTruncated,
                style: TextStyle(color: scheme.tertiary, fontSize: 12),
              ),
            ),
          ),
        if (_actionError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _actionError!,
                style: TextStyle(color: scheme.error, fontSize: 12),
              ),
            ),
          ),
        Expanded(
          child: SingleChildScrollView(
            key: const ValueKey('book-search-results'),
            controller: _resultsController,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rows,
            ),
          ),
        ),
      ],
    );
  }

  Widget _unavailableState(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
    String reason,
  ) {
    final reasonText = reason.isEmpty ? null : fallbackReasonText(l10n, reason);
    return Center(
      key: const ValueKey('book-search-unavailable'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search_off, size: 44, color: scheme.outline),
            const SizedBox(height: 12),
            Text(
              l10n.searchUnavailable,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              l10n.searchUnavailableBody,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13),
            ),
            if (reasonText != null && reasonText != l10n.fallbackUnknown) ...[
              const SizedBox(height: 8),
              Text(
                reasonText,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _highlightedSnippet(
    BuildContext context,
    String snippet,
    String query,
    Color baseColor,
    ColorScheme scheme,
  ) {
    final baseStyle = TextStyle(fontSize: 14, color: baseColor, height: 1.35);
    final trimmedQuery = query.trim();
    if (trimmedQuery.isEmpty) {
      return Text(snippet, style: baseStyle);
    }
    // Use RegExp directly on |snippet| so Unicode case-folding length changes
    // (e.g. Turkish İ -> i\u0307) never produce out-of-bounds substring indices.
    final pattern = RegExp(RegExp.escape(trimmedQuery), caseSensitive: false);
    final matches = pattern.allMatches(snippet).toList();
    if (matches.isEmpty) {
      return Text(snippet, style: baseStyle);
    }
    final spans = <InlineSpan>[];
    var start = 0;
    for (final match in matches) {
      if (match.start > start) {
        spans.add(TextSpan(text: snippet.substring(start, match.start)));
      }
      spans.add(
        TextSpan(
          text: snippet.substring(match.start, match.end),
          style: TextStyle(
            fontWeight: FontWeight.w700,
            backgroundColor: scheme.tertiaryContainer,
            color: scheme.onTertiaryContainer,
          ),
        ),
      );
      start = match.end;
    }
    if (start < snippet.length) {
      spans.add(TextSpan(text: snippet.substring(start)));
    }
    return Text.rich(TextSpan(style: baseStyle, children: spans));
  }
}

// ---------------------------------------------------------------------------
// Outline / table of contents
// ---------------------------------------------------------------------------

class OutlineSheet extends StatefulWidget {
  const OutlineSheet({super.key, required this.controller});

  final EditorController controller;

  @override
  State<OutlineSheet> createState() => _OutlineSheetState();
}

class _OutlineRow {
  const _OutlineRow({
    required this.path,
    required this.node,
    required this.depth,
    required this.hasChildren,
    required this.expanded,
  });

  final String path;
  final BookOutlineNode node;
  final int depth;
  final bool hasChildren;
  final bool expanded;
}

class _OutlineSheetState extends State<OutlineSheet> {
  final Set<String> _expanded = {};
  String? _actionError;

  EditorController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    unawaited(controller.loadReaderInfo());
  }

  List<_OutlineRow> _flatten(
    List<BookOutlineNode> nodes, {
    String prefix = '',
    int depth = 0,
  }) {
    final rows = <_OutlineRow>[];
    for (var i = 0; i < nodes.length; i++) {
      final node = nodes[i];
      final path = '$prefix$i';
      final hasChildren = node.children.isNotEmpty;
      final expanded = _expanded.contains(path);
      rows.add(
        _OutlineRow(
          path: path,
          node: node,
          depth: depth,
          hasChildren: hasChildren,
          expanded: expanded,
        ),
      );
      if (hasChildren && expanded) {
        rows.addAll(_flatten(node.children, prefix: '$path/', depth: depth + 1));
      }
    }
    return rows;
  }

  Future<void> _activate(BookOutlineNode node) async {
    setState(() => _actionError = null);
    if (node.pageIndex != null) {
      final navigated = await controller.goToSourcePage(node.pageIndex!);
      if (!mounted) return;
      if (navigated) {
        Navigator.of(context).pop();
      } else {
        setState(() {
          _actionError = controller.saveStatus == SaveStatus.failed
              ? context.l10n.saveFailedBody
              : context.l10n.errorGeneric;
        });
      }
      return;
    }
    if (node.uri.isNotEmpty) {
      await showExternalLinkDialog(context, node.uri);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: SizedBox(
        key: const ValueKey('outline-sheet'),
        height: _sheetHeight(context, fraction: 0.84),
        child: Column(
          children: [
            _sheetHeader(
              context,
              icon: Icons.toc,
              title: l10n.readerOutline,
            ),
            const Divider(height: 1),
            Expanded(
              child: ListenableBuilder(
                listenable: controller,
                builder: (context, _) {
                  final errorCode = controller.readerInfoError;
                  if (errorCode != null) {
                    return _centeredState(
                      icon: Icons.error_outline,
                      iconColor: scheme.error,
                      title: errorCodeText(l10n, errorCode),
                      body: '',
                      action: OutlinedButton.icon(
                        key: const ValueKey('outline-retry'),
                        onPressed: () => unawaited(controller.loadReaderInfo(refresh: true)),
                        icon: const Icon(Icons.refresh, size: 18),
                        label: Text(l10n.retry),
                      ),
                    );
                  }
                  final info = controller.readerInfo;
                  if (info == null) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (!info.available) {
                    final reason = info.reason.isEmpty
                        ? ''
                        : fallbackReasonText(l10n, info.reason);
                    return _centeredState(
                      icon: Icons.info_outline,
                      iconColor: scheme.outline,
                      title: l10n.readerUnavailableTitle,
                      body: reason.isEmpty || reason == l10n.fallbackUnknown
                          ? l10n.readerUnavailableBody
                          : '${l10n.readerUnavailableBody}\n$reason',
                    );
                  }
                  if (info.outline.isEmpty) {
                    return _centeredState(
                      icon: Icons.toc,
                      iconColor: scheme.outline,
                      title: l10n.outlineEmpty,
                      body: l10n.outlineEmptyBody,
                    );
                  }
                  final rows = _flatten(info.outline);
                  final currentSource = controller.currentSourceIndex;
                  return Column(
                    children: [
                      if (_actionError != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              _actionError!,
                              style: TextStyle(color: scheme.error, fontSize: 12),
                            ),
                          ),
                        ),
                      Expanded(
                        child: ListView.builder(
                          key: const ValueKey('outline-list'),
                          itemCount: rows.length,
                          itemBuilder: (context, index) {
                            final row = rows[index];
                            final node = row.node;
                            final selected =
                                node.pageIndex != null && node.pageIndex == currentSource;
                            final title = node.title.trim().isEmpty
                                ? l10n.untitled
                                : node.title;
                            final docIndex = node.pageIndex == null
                                ? -1
                                : controller.pages.indexWhere(
                                    (page) =>
                                        !page.isNotePage &&
                                        page.sourceIndex == node.pageIndex,
                                  );
                            return Material(
                              color: selected
                                  ? scheme.secondaryContainer.withValues(alpha: 0.6)
                                  : Colors.transparent,
                              child: InkWell(
                                key: ValueKey('outline-node-${row.path}'),
                                onTap: () {
                                  if (node.pageIndex == null &&
                                      node.uri.isEmpty &&
                                      row.hasChildren) {
                                    setState(() {
                                      if (!_expanded.add(row.path)) {
                                        _expanded.remove(row.path);
                                      }
                                    });
                                  } else {
                                    unawaited(_activate(node));
                                  }
                                },
                                child: Padding(
                                  padding: EdgeInsetsDirectional.only(
                                    start: 8 + math.min(row.depth, 6) * 16,
                                    end: 12,
                                    top: 2,
                                    bottom: 2,
                                  ),
                                  child: Row(
                                    children: [
                                      if (row.hasChildren)
                                        IconButton(
                                          key: ValueKey('outline-toggle-${row.path}'),
                                          onPressed: () {
                                            setState(() {
                                              if (!_expanded.add(row.path)) {
                                                _expanded.remove(row.path);
                                              }
                                            });
                                          },
                                          icon: Icon(
                                            row.expanded
                                                ? Icons.expand_more
                                                : Icons.chevron_right,
                                            size: 20,
                                          ),
                                        )
                                      else
                                        const SizedBox(width: 40),
                                      Expanded(
                                        child: Semantics(
                                          button: true,
                                          selected: selected,
                                          label: title,
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(vertical: 12),
                                            child: Text(
                                              title,
                                              maxLines: 3,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontWeight: selected
                                                    ? FontWeight.w600
                                                    : FontWeight.w400,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (docIndex >= 0)
                                        Padding(
                                          padding: const EdgeInsets.only(left: 8),
                                          child: ConstrainedBox(
                                            constraints: const BoxConstraints(
                                              maxWidth: 120,
                                            ),
                                            child: Text(
                                              controller.pageLabelOrNumber(docIndex),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: scheme.onSurfaceVariant,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      if (node.pageIndex == null && node.uri.isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.only(left: 6),
                                          child: Icon(
                                            Icons.open_in_new,
                                            size: 15,
                                            color: scheme.onSurfaceVariant,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Page text
// ---------------------------------------------------------------------------

class PageTextSheet extends StatefulWidget {
  const PageTextSheet({super.key, required this.controller});

  final EditorController controller;

  @override
  State<PageTextSheet> createState() => _PageTextSheetState();
}

class _PageTextSheetState extends State<PageTextSheet> {
  bool _copied = false;
  bool _copyFailed = false;

  EditorController get controller => widget.controller;

  Future<void> _copyAll() async {
    final text = controller.page?.textContent ?? '';
    if (text.isEmpty) return;
    final ok = await copyTextToClipboard(text);
    if (!mounted) return;
    setState(() {
      _copied = ok;
      _copyFailed = !ok;
    });
    if (ok) {
      showReaderSnack(context, context.l10n.copied);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: SizedBox(
        key: const ValueKey('page-text-sheet'),
        height: _sheetHeight(context, fraction: 0.82),
        child: Column(
          children: [
            _sheetHeader(
              context,
              icon: Icons.notes,
              title: l10n.readerPageText,
            ),
            const Divider(height: 1),
            Expanded(
              child: ListenableBuilder(
                listenable: controller,
                builder: (context, _) {
                  final text = controller.page?.textContent ?? '';
                  if (text.trim().isEmpty) {
                    return _centeredState(
                      icon: Icons.notes,
                      iconColor: scheme.outline,
                      title: l10n.pageTextEmpty,
                      body: l10n.pageTextEmptyBody,
                    );
                  }
                  return SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: SelectableText(
                      text,
                      key: const ValueKey('page-text-content'),
                    ),
                  );
                },
              ),
            ),
            ListenableBuilder(
              listenable: controller,
              builder: (context, _) {
                final text = controller.page?.textContent ?? '';
                if (text.trim().isEmpty) return const SizedBox.shrink();
                return SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_copyFailed)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              l10n.copyFailed,
                              key: const ValueKey('page-text-copy-error'),
                              textAlign: TextAlign.center,
                              style: TextStyle(color: scheme.error, fontSize: 12),
                            ),
                          ),
                        FilledButton.icon(
                          key: const ValueKey('page-text-copy'),
                          onPressed: _copyAll,
                          icon: const Icon(Icons.copy_all_outlined, size: 18),
                          label: Text(_copied ? l10n.copied : l10n.copyAll),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Bookmarks
// ---------------------------------------------------------------------------

Future<String?> showBookmarkLabelDialog(
  BuildContext context, {
  String initialValue = '',
}) {
  return showDialog<String>(
    context: context,
    builder: (context) => _BookmarkLabelDialog(initialValue: initialValue),
  );
}

class _BookmarkLabelDialog extends StatefulWidget {
  const _BookmarkLabelDialog({required this.initialValue});

  final String initialValue;

  @override
  State<_BookmarkLabelDialog> createState() => _BookmarkLabelDialogState();
}

class _BookmarkLabelDialogState extends State<_BookmarkLabelDialog> {
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final normalized = normalizeBookmarkLabel(_controller.text);
    if (normalized == null) {
      setState(() => _error = context.l10n.errorInvalidBookmarkLabel);
      return;
    }
    Navigator.of(context).pop(normalized);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.bookmarkLabelTitle),
      content: SizedBox(
        width: 360,
        child: TextField(
          key: const ValueKey('bookmark-label-field'),
          controller: _controller,
          autofocus: true,
          maxLength: maxBookmarkLabelScalars,
          inputFormatters: [Utf8ByteLimitTextInputFormatter(maxBookmarkLabelBytes)],
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            hintText: l10n.bookmarkLabelHint,
            errorText: _error,
            errorMaxLines: 3,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('bookmark-label-save'),
          onPressed: _submit,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

class BookmarksSheet extends StatefulWidget {
  const BookmarksSheet({super.key, required this.controller});

  final EditorController controller;

  @override
  State<BookmarksSheet> createState() => _BookmarksSheetState();
}

class _BookmarksSheetState extends State<BookmarksSheet> {
  String? _error;
  bool _disposed = false;
  bool _copied = false;
  bool _copyFailed = false;
  bool _copying = false;

  EditorController get controller => widget.controller;

  String _markdownFor(AppLocalizations l10n) => bookmarksMarkdown(
    title: controller.meta.title,
    pages: controller.pages,
    bookmarks: controller.bookmarks,
    heading: l10n.readerBookmarks,
    untitled: l10n.untitled,
    sourceLabel: l10n.sourcePageLabel,
    noteLabel: l10n.notePageLabel,
    pageTokenFor: controller.pageLabelOrNumber,
  );

  Future<void> _copyMarkdown() async {
    if (_copying) return;
    final markdown = _markdownFor(context.l10n);
    if (markdown.isEmpty) return;
    final activeController = controller;
    setState(() {
      _copying = true;
      _copyFailed = false;
    });
    final ok = await copyTextToClipboard(markdown);
    if (!mounted ||
        _disposed ||
        !identical(controller, activeController)) {
      if (mounted && !_disposed) {
        setState(() => _copying = false);
      }
      return;
    }
    setState(() {
      _copying = false;
      _copied = ok;
      _copyFailed = !ok;
    });
    if (ok) {
      showReaderSnack(context, context.l10n.copied);
    }
  }

  @override
  void initState() {
    super.initState();
    _scheduleReaderInfoLoad();
  }

  @override
  void didUpdateWidget(covariant BookmarksSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _copied = false;
      _copyFailed = false;
      _copying = false;
      _scheduleReaderInfoLoad();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _scheduleReaderInfoLoad() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _disposed) return;
      maybeAutoLoadReaderInfo(widget.controller);
    });
  }

  Future<void> _editLabel(BookmarkEntry entry) async {
    final label = await showBookmarkLabelDialog(
      context,
      initialValue: entry.label,
    );
    if (label == null || !mounted) return;
    final code = controller.setBookmarkLabel(entry.pageId, label);
    if (!mounted) return;
    if (code != null) {
      setState(() => _error = errorCodeText(context.l10n, code));
      return;
    }
    setState(() {
      _error = null;
      _copied = false;
      _copyFailed = false;
    });
  }

  void _remove(BookmarkEntry entry) {
    final code = controller.removeBookmark(entry.pageId);
    if (!mounted) return;
    setState(() {
      _error = code == null ? null : errorCodeText(context.l10n, code);
      if (code == null) {
        _copied = false;
        _copyFailed = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: SizedBox(
        key: const ValueKey('bookmarks-sheet'),
        height: _sheetHeight(context, fraction: 0.78),
        child: Column(
          children: [
            _sheetHeader(
              context,
              icon: Icons.bookmarks_outlined,
              title: l10n.readerBookmarks,
            ),
            const Divider(height: 1),
            Expanded(
              child: ListenableBuilder(
                listenable: controller,
                builder: (context, _) {
                  final resolvedBookmarks = <({BookmarkEntry entry, int pageIndex})>[
                    for (final entry in controller.bookmarks)
                      if (controller.pages.indexWhere((p) => p.id == entry.pageId) >= 0)
                        (
                          entry: entry,
                          pageIndex: controller.pages.indexWhere(
                            (p) => p.id == entry.pageId,
                          ),
                        ),
                  ];
                  if (resolvedBookmarks.isEmpty) {
                    return _centeredState(
                      icon: Icons.bookmark_border,
                      iconColor: scheme.outline,
                      title: l10n.bookmarksEmpty,
                      body: l10n.bookmarksEmptyBody,
                    );
                  }
                  return Column(
                    children: [
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              _error!,
                              style: TextStyle(color: scheme.error, fontSize: 12),
                            ),
                          ),
                        ),
                      Expanded(
                        child: ListView.separated(
                          key: const ValueKey('bookmarks-list'),
                          itemCount: resolvedBookmarks.length,
                          separatorBuilder: (_, _) => const Divider(height: 1, indent: 16),
                          itemBuilder: (context, index) {
                            final item = resolvedBookmarks[index];
                            final entry = item.entry;
                            final pageIndex = item.pageIndex;
                            final page = controller.pages[pageIndex];
                            final pageToken = controller.pageLabelOrNumber(
                              pageIndex,
                            );
                            final pageLabel = l10n.readingProgressFormat(
                              pageToken,
                              controller.pages.length,
                            );
                            final kindLabel = page.isNotePage
                                ? l10n.notePageLabel
                                : l10n.sourcePageLabel;
                            final title = entry.label.isEmpty ? pageLabel : entry.label;
                            final subtitle = entry.label.isEmpty
                                ? kindLabel
                                : '$pageLabel · $kindLabel';
                            return ListTile(
                              key: ValueKey('bookmark-item-${entry.pageId}'),
                              leading: const Icon(Icons.bookmark),
                              title: Text(
                                title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                subtitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onTap: () => Navigator.of(context).pop(pageIndex),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    key: ValueKey('bookmark-edit-${entry.pageId}'),
                                    tooltip: l10n.bookmarkEditLabel,
                                    onPressed: controller.readOnly
                                        ? null
                                        : () => _editLabel(entry),
                                    icon: const Icon(Icons.edit_outlined, size: 20),
                                  ),
                                  IconButton(
                                    key: ValueKey('bookmark-remove-${entry.pageId}'),
                                    tooltip: l10n.readerBookmarkRemove,
                                    onPressed: controller.readOnly
                                        ? null
                                        : () => _remove(entry),
                                    icon: const Icon(Icons.delete_outline, size: 20),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            ListenableBuilder(
              listenable: controller,
              builder: (context, _) {
                final markdown = _markdownFor(l10n);
                if (markdown.isEmpty) return const SizedBox.shrink();
                return SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_copyFailed)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              l10n.copyFailed,
                              key: const ValueKey('bookmarks-copy-error'),
                              textAlign: TextAlign.center,
                              style: TextStyle(color: scheme.error, fontSize: 12),
                            ),
                          ),
                        FilledButton.icon(
                          key: const ValueKey('bookmarks-copy-markdown'),
                          onPressed: _copying ? null : _copyMarkdown,
                          icon: const Icon(Icons.copy_all_outlined, size: 18),
                          label: Text(
                            _copied
                                ? l10n.copied
                                : l10n.copyBookmarksMarkdown,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Insert note page dialog
// ---------------------------------------------------------------------------

Future<({String placement, PageBackground background})?> showInsertNotePageDialog(
  BuildContext context, {
  PageBackground initialBackground = PageBackground.blank,
}) {
  return showDialog<({String placement, PageBackground background})>(
    context: context,
    builder: (context) => _InsertNotePageDialog(initialBackground: initialBackground),
  );
}

class _InsertNotePageDialog extends StatefulWidget {
  const _InsertNotePageDialog({required this.initialBackground});

  final PageBackground initialBackground;

  @override
  State<_InsertNotePageDialog> createState() => _InsertNotePageDialogState();
}

class _InsertNotePageDialogState extends State<_InsertNotePageDialog> {
  String _placement = 'afterCurrent';
  late PageBackground _background = widget.initialBackground;

  String _backgroundLabel(AppLocalizations l10n, PageBackground background) {
    return switch (background) {
      PageBackground.blank => l10n.bgBlank,
      PageBackground.ruled => l10n.bgRuled,
      PageBackground.grid => l10n.bgGrid,
      PageBackground.dotted => l10n.bgDotted,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.addNotePage),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.paperBackground, style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final background in PageBackground.values)
                  ChoiceChip(
                    key: ValueKey('insert-bg-${background.name}'),
                    label: Text(_backgroundLabel(l10n, background)),
                    selected: _background == background,
                    onSelected: (_) => setState(() => _background = background),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(l10n.insertNotePageBody),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  key: const ValueKey('insert-after-current'),
                  label: Text(l10n.insertAfterCurrent),
                  selected: _placement == 'afterCurrent',
                  onSelected: (_) => setState(() => _placement = 'afterCurrent'),
                ),
                ChoiceChip(
                  key: const ValueKey('insert-at-end'),
                  label: Text(l10n.insertAtEnd),
                  selected: _placement == 'end',
                  onSelected: (_) => setState(() => _placement = 'end'),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('insert-note-confirm'),
          onPressed: () => Navigator.of(context).pop(
            (placement: _placement, background: _background),
          ),
          child: Text(l10n.addPage),
        ),
      ],
    );
  }
}
