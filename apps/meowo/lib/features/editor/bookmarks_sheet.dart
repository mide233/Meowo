part of 'reader_sheets.dart';

// Bookmarks
// ---------------------------------------------------------------------------

Future<String?> showBookmarkLabelDialog(
  BuildContext context, {
  String initialValue = '',
}) {
  return showMeowoDialog<String>(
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
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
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
  const BookmarksSheet({
    super.key,
    required this.controller,
    this.embedded = false,
    this.keepOpenOnNavigate = false,
    this.onSelectPage,
  });

  final EditorController controller;
  final bool embedded;
  final bool keepOpenOnNavigate;
  final ValueChanged<int>? onSelectPage;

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
    final body = Column(
      children: [
        if (!widget.embedded) ...[
          _sheetHeader(
            context,
            icon: Icons.bookmarks_outlined,
            title: l10n.readerBookmarks,
          ),
          const Divider(height: 1),
        ],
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
                            final isBook = controller.meta.isBook;
                            final isInfinite = controller.meta.isInfinite;
                            final pageLabel = isInfinite
                                ? (page.title.trim().isNotEmpty
                                      ? page.title.trim()
                                      : l10n.infiniteSheetDefaultName(
                                          pageIndex + 1,
                                        ))
                                : l10n.readingProgressFormat(
                                    pageToken,
                                    controller.pages.length,
                                  );
                            final String? kindLabel = isBook
                                ? (page.isNotePage
                                      ? l10n.notePageLabel
                                      : l10n.sourcePageLabel)
                                : (isInfinite
                                      ? l10n.infiniteSheetLabel(
                                          pageIndex + 1,
                                          controller.pages.length,
                                        )
                                      : null);
                            final title = entry.label.isEmpty
                                ? pageLabel
                                : entry.label;
                            final subtitle = entry.label.isEmpty
                                ? (kindLabel ?? '')
                                : (kindLabel == null
                                      ? pageLabel
                                      : '$pageLabel · $kindLabel');
                            return ListTile(
                              key: ValueKey('bookmark-item-${entry.pageId}'),
                              leading: const Icon(Icons.bookmark),
                              title: Text(
                                title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: subtitle.isEmpty
                                  ? null
                                  : Text(
                                      subtitle,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                              onTap: () {
                                if (widget.onSelectPage != null) {
                                  widget.onSelectPage!(pageIndex);
                                  if (!widget.keepOpenOnNavigate && mounted) {
                                    Navigator.of(context).maybePop(pageIndex);
                                  }
                                } else {
                                  Navigator.of(context).pop(pageIndex);
                                }
                              },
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
                          icon: MeowoIconSwap(
                            child: Icon(
                              _copied ? Icons.check : Icons.copy_all_outlined,
                              key: ValueKey(_copied),
                              size: 18,
                            ),
                          ),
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
        );
    if (widget.embedded) {
      return KeyedSubtree(
        key: const ValueKey('bookmarks-sheet-embedded'),
        child: body,
      );
    }
    return SafeArea(
      top: false,
      child: SizedBox(
        key: const ValueKey('bookmarks-sheet'),
        height: _sheetHeight(context, fraction: 0.78),
        child: body,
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
  bool isInfinite = false,
}) {
  return showMeowoDialog<({String placement, PageBackground background})>(
    context: context,
    builder: (context) => _InsertNotePageDialog(
      initialBackground: initialBackground,
      isInfinite: isInfinite,
    ),
  );
}

class _InsertNotePageDialog extends StatefulWidget {
  const _InsertNotePageDialog({
    required this.initialBackground,
    this.isInfinite = false,
  });

  final PageBackground initialBackground;
  final bool isInfinite;

  @override
  State<_InsertNotePageDialog> createState() => _InsertNotePageDialogState();
}

class _InsertNotePageDialogState extends State<_InsertNotePageDialog> {
  String _placement = 'afterCurrent';
  late PageBackground _background =
      widget.isInfinite &&
              !kInfinitePageBackgrounds.contains(widget.initialBackground)
          ? PageBackground.blank
          : widget.initialBackground;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final backgrounds = widget.isInfinite
        ? kInfinitePageBackgrounds
        : PageBackground.values;
    return AlertDialog(
      title: Text(widget.isInfinite ? l10n.infiniteAddSheet : l10n.addNotePage),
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
                for (final background in backgrounds)
                  ChoiceChip(
                    key: ValueKey('insert-bg-${background.name}'),
                    label: Text(pageBackgroundLabel(l10n, background)),
                    selected: _background == background,
                    onSelected: (_) => setState(() => _background = background),
                  ),
              ],
            ),
            if (!widget.isInfinite) ...[
              const SizedBox(height: 12),
              Text(l10n.insertNotePageBody),
            ],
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
          child: Text(widget.isInfinite ? l10n.create : l10n.addPage),
        ),
      ],
    );
  }
}
