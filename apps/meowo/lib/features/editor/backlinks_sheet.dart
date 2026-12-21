import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import '../study/image_occlusion_card.dart';
import 'editor_controller.dart';

/// Bidirectional Knowledge Backlinks Inspector showing every Flashcard, Memo,
/// and Todo linked to the active Document (or active Page) via `SourceRef`.
class BacklinksInspectorTab extends StatefulWidget {
  const BacklinksInspectorTab({
    super.key,
    required this.controller,
    this.onSelectPage,
    this.onOpenMemo,
    this.onOpenDocument,
    this.onOpenLocalGraph,
    this.onReviewFlashcards,
    this.keepOpenOnNavigate = false,
  });

  final EditorController controller;
  final ValueChanged<int>? onSelectPage;
  final ValueChanged<String>? onOpenMemo;
  final ValueChanged<String>? onOpenDocument;
  final VoidCallback? onOpenLocalGraph;
  final VoidCallback? onReviewFlashcards;
  final bool keepOpenOnNavigate;

  @override
  State<BacklinksInspectorTab> createState() => _BacklinksInspectorTabState();
}

class _BacklinksInspectorTabState extends State<BacklinksInspectorTab> {
  DocumentBacklinks _links = DocumentBacklinks.empty;
  bool _thisPageOnly = false;
  bool _loading = true;
  Object? _error;
  int _loadGen = 0;
  int _lastPageIndex = -1;

  EditorController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _lastPageIndex = controller.pageIndex;
    controller.addListener(_onControllerChanged);
    unawaited(_reload());
  }

  @override
  void didUpdateWidget(covariant BacklinksInspectorTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _lastPageIndex = controller.pageIndex;
      unawaited(_reload());
    }
  }

  @override
  void dispose() {
    controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted || controller.isDisposed) return;
    if (controller.pageIndex != _lastPageIndex) {
      _lastPageIndex = controller.pageIndex;
      if (_thisPageOnly) {
        unawaited(_reload());
      } else {
        setState(() {});
      }
    }
  }

  Future<void> _reload() async {
    if (controller.isDisposed) return;
    final gen = ++_loadGen;
    final docId = controller.documentId;
    final pageIdx = _thisPageOnly ? controller.pageIndex : null;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final result = await controller.repository.listDocumentBacklinksAsync(
        docId,
        pageIndex: pageIdx,
      );
      if (!mounted || gen != _loadGen || controller.isDisposed) return;
      setState(() {
        _links = result;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  void _jumpToPage(int? pageIndex) {
    if (pageIndex == null) return;
    if (pageIndex < 0 || pageIndex >= controller.pages.length) return;
    if (widget.onSelectPage != null) {
      widget.onSelectPage!(pageIndex);
    } else {
      unawaited(controller.jumpToPage(pageIndex));
    }
    if (!widget.keepOpenOnNavigate && Navigator.of(context).canPop()) {
      Navigator.of(context).pop(pageIndex);
    }
  }

  Future<void> _toggleTodo(TodoItemModel todo) async {
    if (controller.readOnly) return;
    unawaited(HapticFeedback.selectionClick());
    try {
      controller.repository.updateTodoItem(
        id: todo.id,
        completed: !todo.completed,
      );
      await _reload();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(describeError(context.l10n, e))),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final pageLabel = controller.pageLabelOrNumber(controller.pageIndex);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    ChoiceChip(
                      key: const ValueKey('backlinks-filter-all'),
                      visualDensity: VisualDensity.compact,
                      label: Text(l10n.backlinksAllPages),
                      selected: !_thisPageOnly,
                      onSelected: (_) {
                        if (!_thisPageOnly) return;
                        setState(() => _thisPageOnly = false);
                        unawaited(_reload());
                      },
                    ),
                    ChoiceChip(
                      key: const ValueKey('backlinks-filter-page'),
                      visualDensity: VisualDensity.compact,
                      label: Text(l10n.backlinksThisPage(pageLabel)),
                      selected: _thisPageOnly,
                      onSelected: (_) {
                        if (_thisPageOnly) return;
                        _lastPageIndex = controller.pageIndex;
                        setState(() => _thisPageOnly = true);
                        unawaited(_reload());
                      },
                    ),
                  ],
                ),
              ),
              if (widget.onOpenLocalGraph != null)
                IconButton(
                  key: const ValueKey('backlinks-local-graph-btn'),
                  tooltip: l10n.knowledgeGraphTitle,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.hub_outlined, size: 18),
                  onPressed: widget.onOpenLocalGraph,
                ),
              IconButton(
                tooltip: l10n.retry,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                onPressed: () => unawaited(_reload()),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
        Expanded(
          child: _loading && _links.isEmpty
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : _error != null && _links.isEmpty
              ? SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      const SizedBox(height: 18),
                      Icon(
                        Icons.error_outline_rounded,
                        size: 32,
                        color: scheme.error,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        describeError(l10n, _error!),
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: () => unawaited(_reload()),
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: Text(l10n.retry),
                      ),
                    ],
                  ),
                )
              : _links.isEmpty
              ? SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      const SizedBox(height: 18),
                      Icon(
                        Icons.hub_outlined,
                        size: 36,
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.5),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        l10n.backlinksEmpty,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                )
              : ListView(
                  key: const ValueKey('backlinks-list'),
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 20),
                  children: [
                    if (_links.mentioningDocuments.isNotEmpty) ...[
                      _SectionHeader(
                        icon: Icons.link_rounded,
                        title:
                            '${l10n.backlinksMentions} (${_links.mentionCount})',
                      ),
                      for (final doc in _links.mentioningDocuments)
                        _BacklinkTile(
                          key: ValueKey('backlink-mention-${doc.id}'),
                          icon: doc.kind == DocumentKind.book
                              ? Icons.menu_book_outlined
                              : Icons.description_outlined,
                          title: doc.title,
                          onTap: () => widget.onOpenDocument?.call(doc.id),
                        ),
                      const SizedBox(height: 12),
                    ],
                    if (_links.flashcards.isNotEmpty) ...[
                      _SectionHeader(
                        icon: Icons.style_outlined,
                        title:
                            '${l10n.backlinksFlashcards} (${_links.flashcardCount})',
                        trailing: widget.onReviewFlashcards != null
                            ? TextButton(
                                key: const ValueKey('backlinks-review-btn'),
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                ),
                                onPressed: widget.onReviewFlashcards,
                                child: Text(
                                  l10n.backlinksReviewCards(
                                    _links.flashcardCount,
                                  ),
                                ),
                              )
                            : null,
                      ),
                      for (final card in _links.flashcards)
                        Builder(
                          builder: (_) {
                            final summary = summarizeFlashcardFace(
                              card.frontMarkdown,
                              card.backMarkdown,
                            );
                            return _BacklinkTile(
                              key: ValueKey('backlink-fc-${card.id}'),
                              icon: summary.isOcclusion
                                  ? Icons.visibility_off_outlined
                                  : Icons.style_outlined,
                              title: summary.title,
                              subtitle: summary.subtitle,
                              pageLabel: card.sourceRef?.pageLabel ??
                                  (card.sourceRef?.pageIndex != null
                                      ? '${card.sourceRef!.pageIndex! + 1}'
                                      : null),
                              onTap: () => _jumpToPage(card.sourceRef?.pageIndex),
                            );
                          },
                        ),
                      const SizedBox(height: 12),
                    ],
                    if (_links.memos.isNotEmpty) ...[
                      _SectionHeader(
                        icon: Icons.chat_bubble_outline_rounded,
                        title: '${l10n.backlinksMemos} (${_links.memoCount})',
                      ),
                      for (final memo in _links.memos)
                        _BacklinkTile(
                          key: ValueKey('backlink-memo-${memo.id}'),
                          icon: Icons.chat_bubble_outline_rounded,
                          title: (memo.basicMarkdown.trim().isNotEmpty
                                  ? memo.basicMarkdown
                                  : memo.detailMarkdown)
                              .split('\n')
                              .first
                              .trim(),
                          subtitle: memo.sourceRef?.excerpt,
                          pageLabel: memo.sourceRef?.pageLabel ??
                              (memo.sourceRef?.pageIndex != null
                                  ? '${memo.sourceRef!.pageIndex! + 1}'
                                  : null),
                          onTap: () {
                            if (widget.onOpenMemo != null) {
                              widget.onOpenMemo!(memo.id);
                            } else {
                              _jumpToPage(memo.sourceRef?.pageIndex);
                            }
                          },
                        ),
                      const SizedBox(height: 12),
                    ],
                    if (_links.todos.isNotEmpty) ...[
                      _SectionHeader(
                        icon: Icons.check_circle_outline_rounded,
                        title: '${l10n.backlinksTodos} (${_links.todoCount})',
                      ),
                      for (final todo in _links.todos)
                        Card(
                          key: ValueKey('backlink-todo-${todo.id}'),
                          elevation: 0,
                          margin: const EdgeInsets.only(bottom: 6),
                          color: MeowoSurface.cardColor(scheme),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(MeowoRadius.sm),
                            side: BorderSide(
                              color: MeowoSurface.dividerColor(scheme),
                              width: 0.7,
                            ),
                          ),
                          child: ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 0,
                            ),
                            leading: Checkbox(
                              value: todo.completed,
                              onChanged: controller.readOnly
                                  ? null
                                  : (_) => unawaited(_toggleTodo(todo)),
                            ),
                            title: Text(
                              todo.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                decoration: todo.completed
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            ),
                            trailing: todo.sourceRef?.pageIndex != null
                                ? ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 72),
                                    child: Text(
                                      'p.${todo.sourceRef!.pageLabel ?? (todo.sourceRef!.pageIndex! + 1)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(color: scheme.primary),
                                    ),
                                  )
                                : null,
                            onTap: () => _jumpToPage(todo.sourceRef?.pageIndex),
                          ),
                        ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.icon,
    required this.title,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: scheme.primary),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class _BacklinkTile extends StatelessWidget {
  const _BacklinkTile({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.pageLabel,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String? pageLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 6),
      color: MeowoSurface.cardColor(scheme),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MeowoRadius.sm),
        side: BorderSide(color: MeowoSurface.dividerColor(scheme), width: 0.7),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(MeowoRadius.sm),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 15, color: scheme.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      title.isEmpty ? '…' : title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (pageLabel != null && pageLabel!.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 72),
                      child: Text(
                        'p.$pageLabel',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  subtitle!.trim(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
