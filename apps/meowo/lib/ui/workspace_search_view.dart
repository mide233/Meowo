import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/workspace_controller.dart';
import '../core/models.dart';
import '../features/memo/memo_detail_screen.dart';
import '../l10n/count_text.dart';
import '../l10n/error_text.dart';
import '../l10n/l10n.dart';
import 'motion.dart';
import 'surfaces.dart';
import 'tokens.dart';

/// Unified All-Workspace Search results view querying Documents, To Do items,
/// and Memos concurrently off the UI thread and grouping hits with 1-tap jump.
final RegExp _globalSearchWhitespaceRe = RegExp(r'\s+');

class WorkspaceGlobalSearchView extends StatefulWidget {
  const WorkspaceGlobalSearchView({
    super.key,
    required this.workspace,
    required this.query,
    required this.onDismissSearch,
    this.onDismissPreservingQuery,
    this.topContentInset = 0.0,
    this.bottomContentInset = 0.0,
  });

  final WorkspaceController workspace;
  final String query;
  final VoidCallback onDismissSearch;
  final ValueChanged<String>? onDismissPreservingQuery;
  final double topContentInset;
  final double bottomContentInset;

  @override
  State<WorkspaceGlobalSearchView> createState() =>
      _WorkspaceGlobalSearchViewState();
}

class _WorkspaceGlobalSearchViewState extends State<WorkspaceGlobalSearchView> {
  int _gen = 0;
  bool _loading = false;
  Object? _error;
  List<DocumentSummary> _docs = const [];
  List<TodoItemModel> _todos = const [];
  List<MemoItemModel> _memos = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_runSearch());
  }

  @override
  void didUpdateWidget(covariant WorkspaceGlobalSearchView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.query != widget.query ||
        oldWidget.workspace != widget.workspace) {
      unawaited(_runSearch());
    }
  }

  Future<void> _runSearch() async {
    final q = widget.query.trim();
    final gen = ++_gen;
    if (q.isEmpty) {
      if (mounted) {
        setState(() {
          _loading = false;
          _docs = const [];
          _todos = const [];
          _memos = const [];
        });
      }
      return;
    }
    if (mounted) setState(() => _loading = true);
    try {
      final repo = widget.workspace.repository;
      final results = await Future.wait<Object>([
        repo.searchDocumentsAsync(q, includeSnippets: true),
        repo.listTodoItemsAsync(
          filter: TodoSmartFilter.all,
          query: q,
          includeCompleted: true,
        ),
        repo.listMemosAsync(query: q, limit: 40),
      ]);
      if (!mounted || gen != _gen) return;
      final docs = results[0] as List<DocumentSummary>;
      final todos = results[1] as TodoListResult;
      final memos =
          results[2] as ({List<MemoItemModel> memos, int total, bool hasMore});
      setState(() {
        _loading = false;
        _error = null;
        _docs = docs.take(20).toList(growable: false);
        _todos = todos.items.take(20).toList(growable: false);
        _memos = memos.memos
            .take(20)
            .toList(growable: false)
            .reversed
            .toList(growable: false);
      });
    } catch (error) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _loading = false;
        _error = error;
        _docs = const [];
        _todos = const [];
        _memos = const [];
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final total = _docs.length + _todos.length + _memos.length;

    final String stateKey;
    final Widget body;
    if (_loading && total == 0) {
      stateKey = 'loading';
      body = Padding(
        padding: EdgeInsets.only(top: widget.topContentInset),
        child: const Center(child: CircularProgressIndicator.adaptive()),
      );
    } else if (_error != null && total == 0) {
      stateKey = 'error';
      body = Padding(
        padding: EdgeInsets.only(top: widget.topContentInset),
        child: Center(
          key: const ValueKey('global-search-error'),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline_rounded, size: 40, color: scheme.error),
                const SizedBox(height: 10),
                Text(
                  describeError(l10n, _error!),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                FilledButton.tonal(
                  onPressed: _runSearch,
                  child: Text(l10n.retry),
                ),
              ],
            ),
          ),
        ),
      );
    } else if (total == 0) {
      stateKey = 'empty';
      body = Padding(
        padding: EdgeInsets.only(top: widget.topContentInset),
        child: Center(
          key: const ValueKey('global-search-empty'),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.search_off_rounded, size: 40, color: scheme.outline),
                const SizedBox(height: 10),
                Text(
                  l10n.searchNoResults,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Text(
                  l10n.noSearchResultsBody,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      );
    } else {
      stateKey = 'results';
      body = ListView(
        key: const ValueKey('global-search-results'),
        padding: EdgeInsets.fromLTRB(
          14,
          6 + widget.topContentInset,
          14,
          28.0 + widget.bottomContentInset,
        ),
        children: [
          if (_loading)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: LinearProgressIndicator(minHeight: 2),
            ),
          if (_docs.isNotEmpty) ...[
            _sectionHeader(
              context,
              icon: Icons.auto_stories_outlined,
              title: l10n.searchSectionDocuments,
              count: _docs.length,
            ),
            for (final doc in _docs)
              _resultCard(
                context,
                key: ValueKey('global-hit-doc-${doc.id}'),
                icon: switch (doc.kind) {
                  DocumentKind.book => Icons.menu_book_outlined,
                  DocumentKind.infinite => Icons.open_with,
                  DocumentKind.outline => Icons.account_tree_outlined,
                  DocumentKind.paged => Icons.description_outlined,
                },
                title: doc.title.isEmpty ? l10n.untitled : doc.title,
                subtitle: doc.snippets.isNotEmpty
                    ? doc.snippets.first.text
                    : pageCountText(l10n, doc.pageCount),
                onTap: () {
                  unawaited(HapticFeedback.selectionClick());
                  final messenger = ScaffoldMessenger.maybeOf(context);
                  final l10n = context.l10n;
                  widget.onDismissSearch();
                  unawaited(
                    widget.workspace.openDocument(doc.id).catchError((Object error) {
                      if (messenger != null && messenger.mounted) {
                        messenger
                          ..hideCurrentSnackBar()
                          ..showSnackBar(
                            SnackBar(
                              content: Text(describeError(l10n, error)),
                            ),
                          );
                      }
                    }),
                  );
                },
              ),
            const SizedBox(height: 12),
          ],
          if (_todos.isNotEmpty) ...[
            _sectionHeader(
              context,
              icon: Icons.check_circle_outline,
              title: l10n.searchSectionTodos,
              count: _todos.length,
            ),
            for (final item in _todos)
              _resultCard(
                context,
                key: ValueKey('global-hit-todo-${item.id}'),
                icon: item.completed
                    ? Icons.check_circle
                    : Icons.radio_button_unchecked,
                title: item.title,
                strikeTitle: item.completed,
                subtitle: item.note.trim().isNotEmpty
                    ? item.note.trim().replaceAll(_globalSearchWhitespaceRe, ' ')
                    : (item.dueDate ?? ''),
                onTap: () async {
                  unawaited(HapticFeedback.selectionClick());
                  final messenger = ScaffoldMessenger.maybeOf(context);
                  final l10n = context.l10n;
                  try {
                    await widget.workspace.todoController.setQueryAsync(
                      widget.query.trim(),
                    );
                  } catch (error) {
                    if (messenger != null && messenger.mounted) {
                      messenger
                        ..hideCurrentSnackBar()
                        ..showSnackBar(
                          SnackBar(
                            content: Text(describeError(l10n, error)),
                          ),
                        );
                    }
                    return;
                  }
                  if (!mounted) return;
                  widget.workspace.setHomeSection(HomeSection.todo);
                  widget.workspace.todoController.selectSmartFilter(
                    TodoSmartFilter.all,
                  );
                  if (widget.onDismissPreservingQuery != null) {
                    widget.onDismissPreservingQuery!(widget.query);
                  } else {
                    widget.onDismissSearch();
                  }
                },
              ),
            const SizedBox(height: 12),
          ],
          if (_memos.isNotEmpty) ...[
            _sectionHeader(
              context,
              icon: Icons.chat_bubble_outline_rounded,
              title: l10n.searchSectionMemos,
              count: _memos.length,
            ),
            for (final memo in _memos)
              _resultCard(
                context,
                key: ValueKey('global-hit-memo-${memo.id}'),
                icon: Icons.chat_bubble_outline_rounded,
                title: memo.basicMarkdown.trim().isNotEmpty
                    ? memo.basicMarkdown.trim().replaceAll(_globalSearchWhitespaceRe, ' ')
                    : (memo.detailMarkdown.trim().isNotEmpty
                          ? memo.detailMarkdown
                                .trim()
                                .replaceAll(_globalSearchWhitespaceRe, ' ')
                          : l10n.navMemo),
                subtitle: memo.tags.isNotEmpty
                    ? memo.tags.map((t) => '#$t').join(' ')
                    : '',
                onTap: () {
                  unawaited(HapticFeedback.selectionClick());
                  Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => MemoDetailScreen(
                        workspace: widget.workspace,
                        memoId: memo.id,
                      ),
                    ),
                  );
                },
              ),
          ],
        ],
      );
    }

    return MeowoFadeThrough(
      duration: MeowoMotion.enterFast,
      child: KeyedSubtree(key: ValueKey(stateKey), child: body),
    );
  }

  Widget _sectionHeader(
    BuildContext context, {
    required IconData icon,
    required String title,
    required int count,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
      child: Row(
        children: [
          Icon(icon, size: 15, color: scheme.primary),
          const SizedBox(width: 6),
          Text(
            title,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: scheme.outline,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _resultCard(
    BuildContext context, {
    required Key key,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    bool strikeTitle = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        key: key,
        color: MeowoSurface.cardColor(scheme),
        borderRadius: BorderRadius.circular(MeowoRadius.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(MeowoRadius.md),
              border: MeowoSurface.hairlineBorder(context),
            ),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: strikeTitle ? scheme.onSurfaceVariant : scheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                          decoration: strikeTitle
                              ? TextDecoration.lineThrough
                              : null,
                          color: strikeTitle ? scheme.onSurfaceVariant : null,
                        ),
                      ),
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: scheme.outline,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
