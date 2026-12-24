part of 'reader_sheets.dart';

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
  String _snippetQueryCache = '';
  RegExp? _snippetPatternCache;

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
          color: MeowoSurface.floatingTileColor(scheme),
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
    final pattern = _snippetQueryCache == trimmedQuery
        ? _snippetPatternCache!
        : (_snippetPatternCache = RegExp(
            RegExp.escape(trimmedQuery),
            caseSensitive: false,
          ));
    _snippetQueryCache = trimmedQuery;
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
