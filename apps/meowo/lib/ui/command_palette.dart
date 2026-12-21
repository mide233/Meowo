import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/workspace_controller.dart';
import '../core/models.dart';
import '../features/study/knowledge_graph_screen.dart';
import '../features/study/study_review_screen.dart';
import '../l10n/error_text.dart';
import '../l10n/l10n.dart';
import 'surfaces.dart';
import 'tokens.dart';

/// Opens Meowo's Obsidian-grade Global Command Palette (`Ctrl+K` / `Cmd+K`)
/// combining instant workspace commands with live non-trashed document, memo,
/// and task search.
Future<void> showMeowoCommandPalette(
  BuildContext context, {
  required WorkspaceController workspace,
  VoidCallback? onOpenSettings,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => _CommandPaletteDialog(
      workspace: workspace,
      onOpenSettings: onOpenSettings,
    ),
  );
}

class _PaletteAction {
  const _PaletteAction({
    required this.id,
    required this.title,
    this.subtitle,
    required this.icon,
    required this.onRun,
  });

  final String id;
  final String title;
  final String? subtitle;
  final IconData icon;
  final FutureOr<void> Function(BuildContext context) onRun;
}

class _CommandPaletteDialog extends StatefulWidget {
  const _CommandPaletteDialog({
    required this.workspace,
    this.onOpenSettings,
  });

  final WorkspaceController workspace;
  final VoidCallback? onOpenSettings;

  @override
  State<_CommandPaletteDialog> createState() => _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends State<_CommandPaletteDialog> {
  final TextEditingController _query = TextEditingController();
  final ScrollController _scroll = ScrollController();
  late final FocusNode _focus;
  int _selected = 0;

  List<DocumentSummary> _allActiveDocs = const [];
  List<MemoItemModel> _matchedMemos = const [];
  List<TodoItemModel> _matchedTodos = const [];
  String _lastQuery = '';

  @override
  void initState() {
    super.initState();
    _focus = FocusNode(onKeyEvent: _handleKeyEvent);
    try {
      _allActiveDocs = widget.workspace.repository.listDocuments(trash: false);
    } catch (_) {
      _allActiveDocs = const [];
    }
  }

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _refreshMatches(String rawQuery) {
    final q = rawQuery.trim();
    if (q == _lastQuery) return;
    _lastQuery = q;
    if (q.isEmpty) {
      _matchedMemos = const [];
      _matchedTodos = const [];
      return;
    }
    try {
      _matchedMemos = widget.workspace.repository
          .listMemos(query: q, limit: 5)
          .memos;
    } catch (_) {
      _matchedMemos = const [];
    }
    try {
      _matchedTodos = widget.workspace.repository
          .listTodoItems(
            filter: TodoSmartFilter.all,
            query: q,
            includeCompleted: false,
          )
          .items
          .take(5)
          .toList(growable: false);
    } catch (_) {
      _matchedTodos = const [];
    }
  }

  void _scrollToSelected(int index) {
    if (!_scroll.hasClients) return;
    const tileExtent = 56.0;
    final targetTop = index * tileExtent;
    final targetBottom = targetTop + tileExtent;
    final viewport = _scroll.position.viewportDimension;
    final current = _scroll.offset;
    if (targetTop < current) {
      _scroll.jumpTo(targetTop.clamp(0.0, _scroll.position.maxScrollExtent));
    } else if (targetBottom > current + viewport) {
      _scroll.jumpTo(
        (targetBottom - viewport).clamp(0.0, _scroll.position.maxScrollExtent),
      );
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    final actions = _buildActions(context);
    if (key == LogicalKeyboardKey.arrowDown) {
      if (actions.isNotEmpty) {
        final next = (_selected + 1) % actions.length;
        setState(() => _selected = next);
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _scrollToSelected(next),
        );
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (actions.isNotEmpty) {
        final next = (_selected - 1 + actions.length) % actions.length;
        setState(() => _selected = next);
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _scrollToSelected(next),
        );
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (actions.isNotEmpty) {
        _execute(actions[_selected.clamp(0, actions.length - 1)]);
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  List<_PaletteAction> _buildActions(BuildContext context) {
    final l10n = context.l10n;
    final ws = widget.workspace;
    final q = _query.text.trim().toLowerCase();
    final items = <_PaletteAction>[];

    void addCmd(_PaletteAction action) {
      if (q.isEmpty ||
          action.title.toLowerCase().contains(q) ||
          (action.subtitle?.toLowerCase().contains(q) ?? false)) {
        items.add(action);
      }
    }

    if (!ws.readOnly) {
      addCmd(
        _PaletteAction(
          id: 'cmd-new-paged',
          title: l10n.newPaged,
          subtitle: l10n.newDocument,
          icon: Icons.description_outlined,
          onRun: (_) async {
            await ws.createDocument(
              title: l10n.documentTitleDefaultPaged,
              kind: DocumentKind.paged,
            );
          },
        ),
      );
      addCmd(
        _PaletteAction(
          id: 'cmd-new-infinite',
          title: l10n.newInfinite,
          subtitle: l10n.newDocument,
          icon: Icons.all_inclusive_rounded,
          onRun: (_) async {
            await ws.createDocument(
              title: l10n.documentTitleDefaultInfinite,
              kind: DocumentKind.infinite,
            );
          },
        ),
      );
    }

    addCmd(
      _PaletteAction(
        id: 'cmd-study-hub',
        title: l10n.studyHubTitle,
        subtitle: l10n.focusTimerTitle,
        icon: Icons.style_outlined,
        onRun: (ctx) async {
          await Navigator.of(ctx).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => StudyReviewScreen(workspace: ws),
            ),
          );
        },
      ),
    );

    addCmd(
      _PaletteAction(
        id: 'cmd-knowledge-graph',
        title: l10n.knowledgeGraphTitle,
        icon: Icons.hub_outlined,
        onRun: (ctx) async {
          await Navigator.of(ctx).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => KnowledgeGraphScreen(workspace: ws),
            ),
          );
        },
      ),
    );

    addCmd(
      _PaletteAction(
        id: 'cmd-focus-toggle',
        title: ws.focusTimer.running
            ? '${l10n.focusTimerPause} (${ws.focusTimer.formattedTime})'
            : '${l10n.focusTimerStart} ${l10n.focusTimerTitle} (${ws.focusTimer.formattedTime})',
        icon: ws.focusTimer.running
            ? Icons.pause_circle_outline_rounded
            : Icons.timer_outlined,
        onRun: (_) => ws.focusTimer.toggle(),
      ),
    );

    addCmd(
      _PaletteAction(
        id: 'cmd-nav-library',
        title: l10n.navLibrary,
        icon: Icons.menu_book_outlined,
        onRun: (_) async {
          if (ws.activeTab != null) await ws.showLibrary();
          ws.setHomeSection(HomeSection.library);
        },
      ),
    );
    addCmd(
      _PaletteAction(
        id: 'cmd-nav-todo',
        title: l10n.navTodo,
        icon: Icons.check_circle_outline_rounded,
        onRun: (_) async {
          if (ws.activeTab != null) await ws.showLibrary();
          ws.setHomeSection(HomeSection.todo);
        },
      ),
    );
    addCmd(
      _PaletteAction(
        id: 'cmd-nav-memo',
        title: l10n.navMemo,
        icon: Icons.chat_bubble_outline_rounded,
        onRun: (_) async {
          if (ws.activeTab != null) await ws.showLibrary();
          ws.setHomeSection(HomeSection.memo);
        },
      ),
    );

    if (widget.onOpenSettings != null) {
      addCmd(
        _PaletteAction(
          id: 'cmd-settings',
          title: l10n.settings,
          icon: Icons.settings_outlined,
          onRun: (_) => widget.onOpenSettings!(),
        ),
      );
    }

    // Active non-trashed workspace documents (never leaks Trash items).
    final docs = q.isEmpty
        ? _allActiveDocs.take(5).toList()
        : _allActiveDocs
              .where((d) => d.title.toLowerCase().contains(q))
              .take(8)
              .toList();
    for (final doc in docs) {
      items.add(
        _PaletteAction(
          id: 'doc-${doc.id}',
          title: doc.title,
          subtitle: l10n.searchSectionDocuments,
          icon: doc.kind == DocumentKind.book
              ? Icons.auto_stories_outlined
              : Icons.description_outlined,
          onRun: (_) => ws.openDocument(doc.id),
        ),
      );
    }

    for (final m in _matchedMemos) {
      final preview = m.basicMarkdown.trim().isNotEmpty
          ? m.basicMarkdown.trim()
          : m.detailMarkdown.trim();
      if (preview.isEmpty) continue;
      items.add(
        _PaletteAction(
          id: 'memo-${m.id}',
          title: preview.split('\n').first,
          subtitle: l10n.searchSectionMemos,
          icon: Icons.chat_bubble_outline_rounded,
          onRun: (_) => ws.openSourceRef(SourceRef(memoId: m.id)),
        ),
      );
    }

    for (final t in _matchedTodos) {
      items.add(
        _PaletteAction(
          id: 'todo-${t.id}',
          title: t.title,
          subtitle: l10n.searchSectionTodos,
          icon: Icons.check_circle_outline_rounded,
          onRun: (_) async {
            if (ws.activeTab != null) await ws.showLibrary();
            ws.setHomeSection(HomeSection.todo);
          },
        ),
      );
    }

    return items;
  }

  void _execute(_PaletteAction action) {
    final nav = Navigator.of(context);
    final rootContext = nav.context;
    nav.pop();
    unawaited(
      Future<void>.microtask(() async {
        if (!rootContext.mounted) return;
        try {
          await action.onRun(rootContext);
        } catch (e) {
          if (!rootContext.mounted) return;
          ScaffoldMessenger.maybeOf(rootContext)
            ?..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(content: Text(describeError(rootContext.l10n, e))),
            );
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final actions = _buildActions(context);
    final safeIdx = actions.isEmpty ? 0 : _selected.clamp(0, actions.length - 1);

    return Dialog(
      key: const ValueKey('command-palette-dialog'),
      backgroundColor: MeowoSurface.cardColor(scheme),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MeowoRadius.lg),
        side: BorderSide(color: MeowoSurface.dividerColor(scheme), width: 0.9),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
              child: Row(
                children: [
                  Icon(Icons.bolt_rounded, size: 20, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('command-palette-input'),
                      controller: _query,
                      focusNode: _focus,
                      autofocus: true,
                      textInputAction: TextInputAction.go,
                      onChanged: (value) {
                        _refreshMatches(value);
                        setState(() => _selected = 0);
                      },
                      onSubmitted: (_) {
                        final current = _buildActions(context);
                        if (current.isNotEmpty) {
                          _execute(
                            current[_selected.clamp(0, current.length - 1)],
                          );
                        }
                      },
                      decoration: InputDecoration(
                        hintText: l10n.commandPaletteHint,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        isDense: true,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.close,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
            Flexible(
              child: actions.isEmpty
                  ? SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        l10n.commandPaletteEmpty,
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    )
                  : ListView.builder(
                      controller: _scroll,
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemCount: actions.length,
                      itemBuilder: (context, index) {
                        final item = actions[index];
                        final active = index == safeIdx;
                        return ListTile(
                          key: ValueKey('palette-${item.id}'),
                          dense: true,
                          selected: active,
                          selectedTileColor: scheme.primaryContainer
                              .withValues(alpha: 0.45),
                          leading: Icon(
                            item.icon,
                            size: 19,
                            color: active
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                          title: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: item.subtitle == null
                              ? null
                              : Text(
                                  item.subtitle!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                          trailing: active
                              ? Icon(
                                  Icons.subdirectory_arrow_left_rounded,
                                  size: 16,
                                  color: scheme.primary,
                                )
                              : null,
                          onTap: () => _execute(item),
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
