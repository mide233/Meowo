part of 'meowo_app.dart';

/// Embedded Library picker displayed inside an empty split-screen slot when
/// the user enters Split View with only a single open document tab — never
/// auto-creating unwanted notes behind the user's back!
class _SplitLibraryPickerPane extends StatefulWidget {
  const _SplitLibraryPickerPane({
    super.key,
    required this.workspace,
    required this.primaryTab,
    required this.onOpenDocument,
    required this.onCreateNote,
    required this.onCloseSplit,
  });

  final WorkspaceController workspace;
  final EditorController primaryTab;
  final Future<void> Function(String docId) onOpenDocument;
  final Future<void> Function(
    String title,
    DocumentKind kind,
    PageBackground background,
  ) onCreateNote;
  final VoidCallback onCloseSplit;

  @override
  State<_SplitLibraryPickerPane> createState() =>
      _SplitLibraryPickerPaneState();
}

class _SplitLibraryPickerPaneState extends State<_SplitLibraryPickerPane> {
  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.workspace.catalogListenable,
      builder: (context, _) => _buildPicker(context),
    );
  }

  Widget _buildPicker(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final ws = widget.workspace;
    final q = _query.trim().toLowerCase();

    final docs = [
      for (final doc in ws.allActiveDocuments)
        if (!doc.isDeleted &&
            doc.id != widget.primaryTab.documentId &&
            (q.isEmpty ||
                doc.title.toLowerCase().contains(q) ||
                (doc.author?.toLowerCase().contains(q) ?? false)))
          doc,
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

    final primaryTitle = widget.primaryTab.meta.title.trim().isEmpty
        ? l10n.untitled
        : widget.primaryTab.meta.title.trim();

    return ColoredBox(
      color: MeowoSurface.pageColor(scheme),
      child: SafeArea(
        left: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 10, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.splitEmptyPickerTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('split-empty-close-btn'),
                    tooltip: l10n.splitScreenClose,
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.onCloseSplit,
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: MeowoPillSearchField(
                controller: _search,
                hintText: l10n.searchHint,
                clearTooltip: l10n.searchClear,
                onChanged: (v) => setState(() => _query = v),
                onClear: () {
                  _search.clear();
                  setState(() => _query = '');
                },
              ),
            ),
            if (!ws.readOnly)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      key: const ValueKey('split-create-companion-btn'),
                      onPressed: () => unawaited(
                        widget.onCreateNote(
                          truncateUtf8(
                            '$primaryTitle — ${l10n.splitNotesSuffix}',
                            500,
                          ),
                          DocumentKind.paged,
                          PageBackground.cornell,
                        ),
                      ),
                      icon: const Icon(Icons.note_add_outlined, size: 17),
                      label: Text(l10n.splitCreateCompanionNote),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('split-create-paged-btn'),
                      onPressed: () => unawaited(
                        widget.onCreateNote(
                          l10n.untitled,
                          DocumentKind.paged,
                          PageBackground.blank,
                        ),
                      ),
                      icon: const Icon(Icons.description_outlined, size: 17),
                      label: Text(l10n.newPaged),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('split-create-infinite-btn'),
                      onPressed: () => unawaited(
                        widget.onCreateNote(
                          l10n.untitled,
                          DocumentKind.infinite,
                          PageBackground.dotted,
                        ),
                      ),
                      icon: const Icon(Icons.open_with, size: 17),
                      label: Text(l10n.newInfinite),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('split-create-outline-btn'),
                      onPressed: () => unawaited(
                        widget.onCreateNote(
                          l10n.documentTitleDefaultOutline,
                          DocumentKind.outline,
                          PageBackground.blank,
                        ),
                      ),
                      icon: const Icon(Icons.account_tree_outlined, size: 17),
                      label: Text(l10n.newOutline),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: docs.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          l10n.noDocuments,
                          textAlign: TextAlign.center,
                          style: MeowoType.captionStyle(
                            scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
                      itemCount: docs.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, idx) {
                        final doc = docs[idx];
                        final title = doc.title.trim().isEmpty
                            ? l10n.untitled
                            : doc.title.trim();
                        return Material(
                          key: ValueKey('split-picker-doc-${doc.id}'),
                          color: MeowoSurface.cardColor(scheme),
                          shape: MeowoSurface.superellipse(MeowoRadius.md),
                          child: InkWell(
                            customBorder: MeowoSurface.superellipse(
                              MeowoRadius.md,
                            ),
                            onTap: () =>
                                unawaited(widget.onOpenDocument(doc.id)),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 11,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    switch (doc.kind) {
                                      DocumentKind.book =>
                                        Icons.menu_book_outlined,
                                      DocumentKind.infinite => Icons.open_with,
                                      DocumentKind.outline =>
                                        Icons.account_tree_outlined,
                                      DocumentKind.paged =>
                                        Icons.description_outlined,
                                    },
                                    size: 20,
                                    color: scheme.primary,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodyMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          pageCountText(l10n, doc.pageCount),
                                          style: MeowoType.captionStyle(
                                            scheme.onSurfaceVariant,
                                            tabularFigures: true,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (doc.favorite)
                                    Icon(
                                      Icons.star_rounded,
                                      size: 16,
                                      color: scheme.primary,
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
        ),
      ),
    );
  }
}
