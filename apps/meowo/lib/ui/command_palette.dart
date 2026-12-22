import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/workspace_controller.dart';
import '../core/errors.dart';
import '../core/models.dart';
import '../features/editor/citation_sheet.dart';
import '../features/editor/editor_controller.dart';
import '../features/study/knowledge_digest_screen.dart';
import '../features/study/knowledge_graph_screen.dart';
import '../features/study/study_insights_screen.dart';
import '../features/study/study_review_screen.dart';
import '../features/todo/embedded_task_harvester.dart';
import '../l10n/error_text.dart';
import '../l10n/l10n.dart';
import 'command_palette_engine.dart';
import 'surfaces.dart';
import 'tokens.dart';

bool _paletteOpen = false;

/// Opens Meowo's Universal Command & Jump Studio (`Ctrl+K` / `Cmd+K` or `⚡`
/// button), combining fuzzy multi-source jumping (Docs, Active-Doc Outline &
/// Bookmarks, FSRS-5 Flashcards, Unified Tasks including Embedded Note Tasks,
/// Memos) with context-aware workspace & editor actions.
///
/// Re-entrancy guarded so rapid double `Ctrl+K` never stacks duplicate dialogs.
Future<void> showMeowoCommandPalette(
  BuildContext context, {
  required WorkspaceController workspace,
  VoidCallback? onOpenSettings,
  PaletteFilterMode initialMode = PaletteFilterMode.all,
}) async {
  if (_paletteOpen) return;
  _paletteOpen = true;
  try {
    await showDialog<void>(
      context: context,
      builder: (ctx) => _CommandPaletteDialog(
        workspace: workspace,
        onOpenSettings: onOpenSettings,
        initialMode: initialMode,
      ),
    );
  } finally {
    _paletteOpen = false;
  }
}

class _PaletteAction {
  const _PaletteAction({
    required this.id,
    required this.title,
    this.subtitle,
    this.keywords,
    this.badge,
    required this.icon,
    required this.category,
    this.priorityBoost = 0,
    required this.onRun,
  });

  final String id;
  final String title;
  final String? subtitle;
  final String? keywords;
  final String? badge;
  final IconData icon;
  final PaletteFilterMode category;
  final int priorityBoost;
  final FutureOr<void> Function(BuildContext context) onRun;
}

class _ScoredAction {
  const _ScoredAction(this.action, this.score);
  final _PaletteAction action;
  final int score;
}

class _CommandPaletteDialog extends StatefulWidget {
  const _CommandPaletteDialog({
    required this.workspace,
    this.onOpenSettings,
    this.initialMode = PaletteFilterMode.all,
  });

  final WorkspaceController workspace;
  final VoidCallback? onOpenSettings;
  final PaletteFilterMode initialMode;

  @override
  State<_CommandPaletteDialog> createState() => _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends State<_CommandPaletteDialog> {
  final TextEditingController _query = TextEditingController();
  final ScrollController _scroll = ScrollController();
  late final FocusNode _focus;
  late PaletteFilterMode _selectedMode;
  int _selected = 0;

  List<DocumentSummary> _allActiveDocs = const [];
  List<FlashcardModel> _flashcards = const [];
  List<TodoItemModel> _allOpenTodos = const [];
  List<EmbeddedMarkdownTask> _embeddedTasks = const [];
  List<MemoItemModel> _matchedMemos = const [];
  bool _flashcardsLoaded = false;
  bool _todosLoaded = false;
  bool _embeddedLoaded = false;
  String _lastMemoQuery = '';
  Timer? _memoDebounce;

  // O(1) ranked list memoization across hover & arrow navigation rebuilds.
  int _dataVersion = 0;
  String? _cachedQueryText;
  PaletteFilterMode? _cachedMode;
  int _cachedDataVersion = -1;
  List<_PaletteAction> _cachedActions = const [];

  bool get _hasActiveTab {
    final tab = widget.workspace.activeTab;
    return tab != null && !tab.isDisposed;
  }

  @override
  void initState() {
    super.initState();
    _selectedMode =
        (widget.initialMode == PaletteFilterMode.outline && !_hasActiveTab)
        ? PaletteFilterMode.all
        : widget.initialMode;
    _focus = FocusNode(onKeyEvent: _handleKeyEvent);
    final ws = widget.workspace;
    final docs = ws.allActiveDocuments.toList();
    docs.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    _allActiveDocs = List.unmodifiable(docs);

    // Kick off lazy outline load for books so `# Outline` is populated promptly.
    final activeTab = ws.activeTab;
    if (activeTab != null &&
        !activeTab.isDisposed &&
        activeTab.meta.isBook &&
        activeTab.readerInfo == null) {
      unawaited(
        activeTab.loadReaderInfo().then((_) {
          if (!mounted) return;
          setState(() => _dataVersion++);
        }),
      );
    }

    _ensureSourcesForMode(_selectedMode, '');
  }

  @override
  void dispose() {
    _memoDebounce?.cancel();
    _query.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _ensureFlashcardsLoaded() {
    if (_flashcardsLoaded) return;
    _flashcardsLoaded = true;
    try {
      _flashcards = widget.workspace.repository
          .listFlashcards(limit: 200)
          .flashcards;
    } catch (_) {
      _flashcards = const [];
    }
    _dataVersion++;
  }

  void _ensureTodosAndEmbeddedLoaded() {
    if (!_todosLoaded) {
      _todosLoaded = true;
      try {
        _allOpenTodos = widget.workspace.repository
            .listTodoItems(
              filter: TodoSmartFilter.all,
              includeCompleted: false,
            )
            .items;
      } catch (_) {
        _allOpenTodos = const [];
      }
      _dataVersion++;
    }
    if (!_embeddedLoaded) {
      _embeddedLoaded = true;
      try {
        _embeddedTasks = harvestWorkspaceEmbeddedTasks(
          workspace: widget.workspace,
          cache: widget.workspace.embeddedTaskCache,
        ).where((t) => !t.completed).toList(growable: false);
      } catch (_) {
        _embeddedTasks = const [];
      }
      _dataVersion++;
    }
  }

  void _ensureSourcesForMode(PaletteFilterMode mode, String query) {
    if (mode == PaletteFilterMode.flashcards ||
        (mode == PaletteFilterMode.all && query.isNotEmpty)) {
      _ensureFlashcardsLoaded();
    }
    if (mode == PaletteFilterMode.tasks ||
        (mode == PaletteFilterMode.all && query.isNotEmpty)) {
      _ensureTodosAndEmbeddedLoaded();
    }
    if (mode == PaletteFilterMode.outline) {
      final activeTab = widget.workspace.activeTab;
      if (activeTab != null &&
          !activeTab.isDisposed &&
          activeTab.meta.isBook &&
          activeTab.readerInfo == null) {
        unawaited(
          activeTab.loadReaderInfo().then((_) {
            if (!mounted) return;
            setState(() => _dataVersion++);
          }),
        );
      }
    }
  }

  void _refreshDynamicSources(String rawQuery) {
    final parsed = parsePaletteQuery(
      rawQuery,
      explicitMode: _selectedMode,
      hasActiveDocument: _hasActiveTab,
    );
    _ensureSourcesForMode(parsed.mode, parsed.query);

    _memoDebounce?.cancel();
    if (parsed.mode == PaletteFilterMode.all && parsed.query.isNotEmpty) {
      if (parsed.query != _lastMemoQuery) {
        final q = parsed.query;
        _memoDebounce = Timer(const Duration(milliseconds: 120), () {
          if (!mounted) return;
          _lastMemoQuery = q;
          try {
            _matchedMemos = widget.workspace.repository
                .listMemos(query: q, limit: 6)
                .memos;
          } catch (_) {
            _matchedMemos = const [];
          }
          setState(() => _dataVersion++);
        });
      }
    } else if (_matchedMemos.isNotEmpty || _lastMemoQuery.isNotEmpty) {
      _lastMemoQuery = '';
      _matchedMemos = const [];
      _dataVersion++;
    }
  }

  void _scrollToSelected(int index) {
    if (!_scroll.hasClients) return;
    const tileExtent = 58.0;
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
    // Never steal Enter/Arrow keys from an active CJK IME candidate menu.
    final composing = _query.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    final actions = _getRankedActions(context);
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

  List<_PaletteAction> _buildContextEditorActions(
    BuildContext context,
    EditorController tab,
  ) {
    final l10n = context.l10n;
    final actions = <_PaletteAction>[];

    if (tab.meta.isBook) {
      actions.add(
        _PaletteAction(
          id: 'ctx-toggle-reader-mode',
          title: tab.readerMode ? l10n.readerAnnotate : l10n.readingMode,
          subtitle: l10n.paletteSectionActiveDoc,
          keywords: 'reader annotate mode book',
          icon: tab.readerMode ? Icons.draw_outlined : Icons.menu_book_outlined,
          category: PaletteFilterMode.commands,
          priorityBoost: 240,
          onRun: (_) async {
            if (tab.isDisposed) return;
            final enteringReader = !tab.readerMode;
            if (enteringReader && tab.readerLayout == ReaderLayout.scroll) {
              final saved = await tab.flush();
              if (!saved || tab.hasUnsavedChanges) {
                throw MeowoException(
                  'save_failed',
                  'Unable to save pending edits before switching mode.',
                );
              }
            }
            if (!enteringReader && tab.readerLayout == ReaderLayout.scroll) {
              if (tab.scrollAnchorIndex != tab.pageIndex) {
                final jumped = await tab.goToPage(tab.scrollAnchorIndex);
                if (!jumped && tab.saveStatus == SaveStatus.failed) {
                  throw MeowoException(
                    'save_failed',
                    'Unable to save pending edits before switching mode.',
                  );
                }
              }
            }
            tab.setReaderMode(enteringReader);
            if (enteringReader) {
              tab.setTool(EditorTool.hand);
            } else if (!tab.readOnly) {
              tab.setTool(EditorTool.pen);
            }
          },
        ),
      );
      actions.add(
        _PaletteAction(
          id: 'ctx-toggle-reader-layout',
          title: tab.readerLayout == ReaderLayout.scroll
              ? l10n.readerLayoutPaged
              : l10n.readerLayoutScroll,
          subtitle: l10n.paletteToggleReaderLayout,
          keywords: 'scroll paged layout reader',
          icon: tab.readerLayout == ReaderLayout.scroll
              ? Icons.chrome_reader_mode_outlined
              : Icons.view_day_outlined,
          category: PaletteFilterMode.commands,
          priorityBoost: 220,
          onRun: (_) async {
            if (tab.isDisposed) return;
            final toScroll = tab.readerLayout != ReaderLayout.scroll;
            if (toScroll) {
              final saved = await tab.flush();
              if (!saved || tab.hasUnsavedChanges) {
                throw MeowoException(
                  'save_failed',
                  'Unable to save pending edits before switching layout.',
                );
              }
              tab.setReaderLayout(ReaderLayout.scroll);
            } else {
              if (tab.scrollAnchorIndex != tab.pageIndex) {
                final jumped = await tab.goToPage(tab.scrollAnchorIndex);
                if (!jumped && tab.saveStatus == SaveStatus.failed) {
                  throw MeowoException(
                    'save_failed',
                    'Unable to save pending edits before switching layout.',
                  );
                }
              }
              tab.setReaderLayout(ReaderLayout.paged);
            }
          },
        ),
      );
      actions.add(
        _PaletteAction(
          id: 'ctx-cycle-reading-theme',
          title: l10n.paletteCycleTheme,
          subtitle: l10n.paletteSectionActiveDoc,
          keywords: 'theme dark sepia mint paper',
          icon: Icons.contrast_rounded,
          category: PaletteFilterMode.commands,
          priorityBoost: 210,
          onRun: (_) {
            if (tab.isDisposed) return;
            final values = ReadingTheme.values;
            final next =
                values[(values.indexOf(tab.readingTheme) + 1) % values.length];
            tab.setReadingTheme(next);
          },
        ),
      );
      actions.add(
        _PaletteAction(
          id: 'ctx-companion-peek',
          title: l10n.companionPeekTitle,
          subtitle: l10n.paletteSectionActiveDoc,
          keywords: 'companion note peek split study board',
          icon: Icons.sticky_note_2_outlined,
          category: PaletteFilterMode.commands,
          priorityBoost: 208,
          onRun: (ctx) async {
            if (tab.isDisposed) return;
            await showMobileCompanionPeekSheet(
              ctx,
              workspace: widget.workspace,
              bookController: tab,
            );
          },
        ),
      );
    }

    actions.add(
      _PaletteAction(
        id: 'ctx-citation-studio',
        title: l10n.citationStudioTitle,
        subtitle: l10n.paletteSectionActiveDoc,
        keywords: 'citation bibtex apa mla ieee chicago obsidian export quote',
        icon: Icons.format_quote_rounded,
        category: PaletteFilterMode.commands,
        priorityBoost: 205,
        onRun: (ctx) async {
          if (tab.isDisposed) return;
          await showCitationSheet(
            ctx,
            controller: tab,
            quotedText: tab.hasTextSelection ? tab.selectedText : null,
          );
        },
      ),
    );

    if (tab.meta.isInfinite) {
      if (!tab.readOnly && tab.pageHasMindmapConnectors) {
        actions.add(
          _PaletteAction(
            id: 'ctx-mindmap-relayout',
            title: l10n.mindmapRelayoutTree,
            subtitle: l10n.paletteSectionActiveDoc,
            keywords: 'mindmap tree layout arrange',
            icon: Icons.account_tree_outlined,
            category: PaletteFilterMode.commands,
            priorityBoost: 250,
            onRun: (_) {
              if (!tab.isDisposed) tab.relayoutMindmapTree();
            },
          ),
        );
      }
      actions.add(
        _PaletteAction(
          id: 'ctx-infinite-fit',
          title: l10n.paletteFitContent,
          subtitle: l10n.paletteSectionActiveDoc,
          keywords: 'fit zoom board canvas',
          icon: Icons.fit_screen_outlined,
          category: PaletteFilterMode.commands,
          priorityBoost: 230,
          onRun: (_) {
            if (!tab.isDisposed) tab.requestViewportFit();
          },
        ),
      );
    }

    if (!tab.readOnly && !tab.readerMode) {
      actions.add(
        _PaletteAction(
          id: 'ctx-toggle-ruler',
          title: tab.brushState.rulerOpen ? l10n.rulerHide : l10n.toolRuler,
          subtitle: l10n.paletteSectionActiveDoc,
          keywords: 'ruler straightedge geometry',
          icon: Icons.straighten_rounded,
          category: PaletteFilterMode.commands,
          priorityBoost: 200,
          onRun: (_) {
            if (!tab.isDisposed) tab.brushState.toggleRuler();
          },
        ),
      );
      if (!tab.meta.isInfinite) {
        actions.add(
          _PaletteAction(
            id: 'ctx-toggle-zoom-window',
            title: l10n.zoomWindow,
            subtitle: l10n.paletteSectionActiveDoc,
            keywords: 'zoom magnify handwriting',
            icon: Icons.zoom_in_rounded,
            category: PaletteFilterMode.commands,
            priorityBoost: 195,
            onRun: (_) {
              if (tab.isDisposed) return;
              final page = tab.page;
              tab.brushState.toggleZoomWindow(
                pageSize: page == null ? null : Size(page.width, page.height),
              );
            },
          ),
        );
      }
      if (tab.pageHasTapeStrokes) {
        actions.add(
          _PaletteAction(
            id: 'ctx-toggle-tape',
            title: tab.allPageTapeRevealed
                ? l10n.tapeCoverAll
                : l10n.tapeRevealAll,
            subtitle: l10n.paletteSectionActiveDoc,
            keywords: 'tape occlusion recall',
            icon: tab.allPageTapeRevealed
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
            category: PaletteFilterMode.commands,
            priorityBoost: 190,
            onRun: (_) {
              if (!tab.isDisposed) tab.toggleAllTapeVisibility();
            },
          ),
        );
      }
    }

    return actions;
  }

  List<_PaletteAction> _buildOutlineAndBookmarkActions(
    BuildContext context,
    EditorController tab,
  ) {
    final l10n = context.l10n;
    final items = <_PaletteAction>[];

    // Bookmarks first (fast high-intent anchors).
    for (final b in tab.bookmarks.take(40)) {
      final pageIdx = tab.pages.indexWhere((s) => s.id == b.pageId);
      if (pageIdx < 0) continue;
      final pageBadge = tab.pageLabelOrNumber(pageIdx);
      final label = b.label.trim().isNotEmpty
          ? b.label.trim()
          : '${l10n.paletteSectionBookmarks} $pageBadge';
      items.add(
        _PaletteAction(
          id: 'bm-${b.pageId}',
          title: label,
          subtitle: '${l10n.paletteSectionBookmarks} · $pageBadge',
          keywords: 'bookmark page $pageBadge ${pageIdx + 1}',
          badge: pageBadge,
          icon: Icons.bookmark_rounded,
          category: PaletteFilterMode.outline,
          priorityBoost: 140,
          onRun: (_) async {
            if (tab.isDisposed) return;
            final ok = await tab.jumpToPage(pageIdx);
            if (!ok && tab.saveStatus == SaveStatus.failed) {
              throw MeowoException(
                'save_failed',
                'Unable to save pending edits before jumping.',
              );
            }
          },
        ),
      );
    }

    // Active book TOC outline headings (flatten cleanly up to 80 items).
    final outline = tab.readerInfo?.outline ?? const <BookOutlineNode>[];
    var added = 0;
    void walk(List<BookOutlineNode> nodes, int depth) {
      for (final node in nodes) {
        if (added >= 80) return;
        final targetIdx = node.pageIndex;
        if (targetIdx != null && targetIdx >= 0) {
          final pageIndex = tab.pages.indexWhere(
            (p) => !p.isNotePage && p.sourceIndex == targetIdx,
          );
          if (pageIndex >= 0) {
            final cleanTitle = node.title.trim().isEmpty
                ? l10n.untitled
                : node.title.trim();
            final prefix = depth > 0 ? '${'  ' * depth}› ' : '';
            final pageBadge = tab.pageLabelOrNumber(pageIndex);
            items.add(
              _PaletteAction(
                id: 'toc-$added-$targetIdx',
                title: '$prefix$cleanTitle',
                subtitle: l10n.paletteSectionActiveDoc,
                keywords: 'heading chapter toc $cleanTitle $pageBadge',
                badge: pageBadge,
                icon: Icons.format_list_bulleted_rounded,
                category: PaletteFilterMode.outline,
                priorityBoost: 110 - depth * 10,
                onRun: (_) async {
                  if (tab.isDisposed) return;
                  final ok = await tab.jumpToPage(pageIndex);
                  if (!ok && tab.saveStatus == SaveStatus.failed) {
                    throw MeowoException(
                      'save_failed',
                      'Unable to save pending edits before jumping.',
                    );
                  }
                },
              ),
            );
            added++;
          }
        }
        if (node.children.isNotEmpty) {
          walk(node.children, depth + 1);
        }
      }
    }

    walk(outline, 0);
    return items;
  }

  List<_PaletteAction> _getRankedActions(BuildContext context) {
    final text = _query.text;
    if (_cachedQueryText == text &&
        _cachedMode == _selectedMode &&
        _cachedDataVersion == _dataVersion) {
      return _cachedActions;
    }
    _cachedQueryText = text;
    _cachedMode = _selectedMode;
    _cachedDataVersion = _dataVersion;
    _cachedActions = _buildRankedActions(context);
    return _cachedActions;
  }

  List<_PaletteAction> _buildRankedActions(BuildContext context) {
    final l10n = context.l10n;
    final ws = widget.workspace;
    final parsed = parsePaletteQuery(
      _query.text,
      explicitMode: _selectedMode,
      hasActiveDocument: _hasActiveTab,
    );
    final mode = parsed.mode;
    final q = parsed.query;
    final candidates = <_PaletteAction>[];

    // 1. Workspace & Active-Document Commands.
    if (mode == PaletteFilterMode.all || mode == PaletteFilterMode.commands) {
      final activeTab = ws.activeTab;
      if (activeTab != null && !activeTab.isDisposed) {
        candidates.addAll(_buildContextEditorActions(context, activeTab));
      }
      if (!ws.readOnly) {
        candidates.addAll([
          _PaletteAction(
            id: 'cmd-new-paged',
            title: l10n.newPaged,
            subtitle: l10n.newDocument,
            keywords: 'create note page',
            icon: Icons.description_outlined,
            category: PaletteFilterMode.commands,
            priorityBoost: 120,
            onRun: (_) async {
              await ws.createDocument(
                title: l10n.documentTitleDefaultPaged,
                kind: DocumentKind.paged,
              );
            },
          ),
          _PaletteAction(
            id: 'cmd-new-infinite',
            title: l10n.newInfinite,
            subtitle: l10n.newDocument,
            keywords: 'create study board mindmap canvas infinite',
            icon: Icons.all_inclusive_rounded,
            category: PaletteFilterMode.commands,
            priorityBoost: 118,
            onRun: (_) async {
              await ws.createDocument(
                title: l10n.documentTitleDefaultInfinite,
                kind: DocumentKind.infinite,
              );
            },
          ),
        ]);
      }
      candidates.addAll([
        _PaletteAction(
          id: 'cmd-study-hub',
          title: l10n.studyHubTitle,
          subtitle: l10n.cockpitReviewTitle,
          keywords: 'fsrs flashcards review study anki',
          icon: Icons.style_outlined,
          category: PaletteFilterMode.commands,
          priorityBoost: 115,
          onRun: (ctx) async {
            await Navigator.of(ctx).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => StudyReviewScreen(workspace: ws),
              ),
            );
          },
        ),
        _PaletteAction(
          id: 'cmd-knowledge-graph',
          title: l10n.knowledgeGraphTitle,
          keywords: 'graph links backlinks network',
          icon: Icons.hub_outlined,
          category: PaletteFilterMode.commands,
          priorityBoost: 112,
          onRun: (ctx) async {
            await Navigator.of(ctx).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => KnowledgeGraphScreen(workspace: ws),
              ),
            );
          },
        ),
        _PaletteAction(
          id: 'cmd-knowledge-digest',
          title: l10n.digestStudioTitle,
          subtitle: l10n.digestDailyEchoes,
          keywords: 'digest highlights echoes tags readwise resurface #tag',
          icon: Icons.auto_awesome_outlined,
          category: PaletteFilterMode.commands,
          priorityBoost: 111,
          onRun: (ctx) async {
            await Navigator.of(ctx).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => KnowledgeDigestScreen(workspace: ws),
              ),
            );
          },
        ),
        _PaletteAction(
          id: 'cmd-study-insights',
          title: l10n.insightsTitle,
          subtitle: l10n.insightsHeatmapTitle,
          keywords:
              'insights heatmap streak rings analytics stats pace eta report 洞察 热力图 连胜 目标 周报 统计 阅读进度',
          icon: Icons.insights_rounded,
          category: PaletteFilterMode.commands,
          priorityBoost: 110,
          onRun: (ctx) async {
            await Navigator.of(ctx).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => StudyInsightsScreen(workspace: ws),
              ),
            );
          },
        ),
        _PaletteAction(
          id: 'cmd-focus-toggle',
          title: ws.focusTimer.running
              ? '${l10n.focusTimerPause} (${ws.focusTimer.formattedTime})'
              : '${l10n.focusTimerStart} ${l10n.focusTimerTitle} (${ws.focusTimer.formattedTime})',
          keywords: 'pomodoro timer focus',
          icon: ws.focusTimer.running
              ? Icons.pause_circle_outline_rounded
              : Icons.timer_outlined,
          category: PaletteFilterMode.commands,
          priorityBoost: 105,
          onRun: (_) => ws.focusTimer.toggle(),
        ),
        _PaletteAction(
          id: 'cmd-nav-library',
          title: l10n.navLibrary,
          keywords: 'home bookshelf docs',
          icon: Icons.menu_book_outlined,
          category: PaletteFilterMode.commands,
          priorityBoost: 95,
          onRun: (_) async {
            if (ws.activeTab != null) await ws.showLibrary();
            ws.setHomeSection(HomeSection.library);
          },
        ),
        _PaletteAction(
          id: 'cmd-nav-todo',
          title: l10n.navTodo,
          keywords: 'tasks checklist my day',
          icon: Icons.check_circle_outline_rounded,
          category: PaletteFilterMode.commands,
          priorityBoost: 94,
          onRun: (_) async {
            if (ws.activeTab != null) await ws.showLibrary();
            ws.setHomeSection(HomeSection.todo);
          },
        ),
        _PaletteAction(
          id: 'cmd-nav-memo',
          title: l10n.navMemo,
          keywords: 'quick note chat bubble',
          icon: Icons.chat_bubble_outline_rounded,
          category: PaletteFilterMode.commands,
          priorityBoost: 93,
          onRun: (_) async {
            if (ws.activeTab != null) await ws.showLibrary();
            ws.setHomeSection(HomeSection.memo);
          },
        ),
        if (widget.onOpenSettings != null)
          _PaletteAction(
            id: 'cmd-settings',
            title: l10n.settings,
            keywords: 'preferences language theme backup',
            icon: Icons.settings_outlined,
            category: PaletteFilterMode.commands,
            priorityBoost: 90,
            onRun: (_) => widget.onOpenSettings!(),
          ),
      ]);
    }

    // 2. Active-Document Outline & Bookmarks (`#`).
    if (mode == PaletteFilterMode.outline ||
        (mode == PaletteFilterMode.all && q.isNotEmpty)) {
      final activeTab = ws.activeTab;
      if (activeTab != null && !activeTab.isDisposed) {
        candidates.addAll(_buildOutlineAndBookmarkActions(context, activeTab));
      }
    }

    // 3. Recent & Non-Trashed Workspace Documents.
    if (mode == PaletteFilterMode.all) {
      final docSlice = q.isEmpty ? _allActiveDocs.take(6) : _allActiveDocs;
      var rank = 0;
      for (final doc in docSlice) {
        final isOpen = ws.tabs.any((t) => t.documentId == doc.id);
        candidates.add(
          _PaletteAction(
            id: 'doc-${doc.id}',
            title: doc.title.trim().isEmpty ? l10n.untitled : doc.title,
            subtitle: q.isEmpty
                ? l10n.paletteSectionRecent
                : l10n.searchSectionDocuments,
            keywords: doc.kind.name,
            badge: isOpen ? '●' : null,
            icon: switch (doc.kind) {
              DocumentKind.book => Icons.auto_stories_outlined,
              DocumentKind.infinite => Icons.all_inclusive_rounded,
              DocumentKind.paged => Icons.description_outlined,
            },
            category: PaletteFilterMode.all,
            priorityBoost: 150 - rank.clamp(0, 60),
            onRun: (_) => ws.openDocument(doc.id),
          ),
        );
        rank++;
      }
    }

    // 4. FSRS-5 Flashcards (`?`).
    if (mode == PaletteFilterMode.flashcards ||
        (mode == PaletteFilterMode.all && q.isNotEmpty)) {
      final cardSlice = q.isEmpty ? _flashcards.take(15) : _flashcards;
      for (final card in cardSlice) {
        final isOcclusion = card.frontMarkdown.trimLeft().startsWith(
          '```meowo-occlusion',
        );
        final deck = card.deck.trim();
        final String preview;
        if (isOcclusion) {
          preview = deck.isNotEmpty
              ? '${l10n.paletteImageOcclusionCard} · $deck'
              : l10n.paletteImageOcclusionCard;
        } else {
          preview = card.frontMarkdown
              .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '')
              .replaceAll(RegExp(r'#{1,6}\s+'), '')
              .replaceAll(RegExp(r'\*\*|\*|__|~~|`'), '')
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
        }
        if (preview.isEmpty) continue;
        final subtitle = deck.isNotEmpty
            ? '${l10n.paletteSectionFlashcards} · $deck'
            : l10n.paletteSectionFlashcards;
        candidates.add(
          _PaletteAction(
            id: 'card-${card.id}',
            title: preview.length > 76 ? '${preview.substring(0, 76)}…' : preview,
            subtitle: subtitle,
            keywords: '$deck ${isOcclusion ? 'occlusion image' : ''}',
            icon: isOcclusion
                ? Icons.photo_filter_outlined
                : Icons.style_outlined,
            category: PaletteFilterMode.flashcards,
            priorityBoost: 80,
            onRun: (ctx) async {
              await Navigator.of(ctx).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => StudyReviewScreen(
                    workspace: ws,
                    initialDeck: deck.isEmpty ? null : deck,
                  ),
                ),
              );
            },
          ),
        );
      }
    }

    // 5. Unified Tasks (`@`): Native To Do + Sprint 28 Embedded Markdown Tasks!
    if (mode == PaletteFilterMode.tasks ||
        (mode == PaletteFilterMode.all && q.isNotEmpty)) {
      for (final t in _allOpenTodos.take(q.isEmpty ? 15 : 80)) {
        candidates.add(
          _PaletteAction(
            id: 'todo-${t.id}',
            title: t.title,
            subtitle: l10n.searchSectionTodos,
            icon: Icons.check_circle_outline_rounded,
            category: PaletteFilterMode.tasks,
            priorityBoost: 85,
            onRun: (_) async {
              if (ws.activeTab != null) await ws.showLibrary();
              ws.setHomeSection(HomeSection.todo);
            },
          ),
        );
      }
      for (final et in _embeddedTasks.take(q.isEmpty ? 15 : 80)) {
        final src = et.sourceTitle.trim().isEmpty
            ? l10n.untitled
            : et.sourceTitle.trim();
        candidates.add(
          _PaletteAction(
            id: 'etask-${et.key}',
            title: et.title,
            subtitle: '${l10n.todoFromNotes} · $src',
            keywords: src,
            icon: Icons.task_alt_rounded,
            category: PaletteFilterMode.tasks,
            priorityBoost: 84,
            onRun: (_) => openEmbeddedTaskSource(workspace: ws, task: et),
          ),
        );
      }
    }

    // 6. Memos (debounced live query match in unified mode).
    if (mode == PaletteFilterMode.all && q.isNotEmpty) {
      for (final m in _matchedMemos) {
        final preview = m.basicMarkdown.trim().isNotEmpty
            ? m.basicMarkdown.trim()
            : m.detailMarkdown.trim();
        if (preview.isEmpty) continue;
        candidates.add(
          _PaletteAction(
            id: 'memo-${m.id}',
            title: preview.split('\n').first,
            subtitle: l10n.searchSectionMemos,
            icon: Icons.chat_bubble_outline_rounded,
            category: PaletteFilterMode.all,
            priorityBoost: 75,
            onRun: (_) => ws.openSourceRef(SourceRef(memoId: m.id)),
          ),
        );
      }
    }

    if (q.isEmpty) {
      candidates.sort((a, b) => b.priorityBoost.compareTo(a.priorityBoost));
      return candidates.take(24).toList(growable: false);
    }

    final scored = <_ScoredAction>[];
    for (final c in candidates) {
      final s = fuzzyScoreEntry(
        q,
        title: c.title,
        subtitle: c.subtitle,
        keywords: c.keywords,
      );
      if (s >= 0) {
        scored.add(_ScoredAction(c, s + (c.priorityBoost ~/ 4)));
      }
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    return [for (final s in scored.take(30)) s.action];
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

  void _selectMode(PaletteFilterMode mode) {
    setState(() {
      _selectedMode = mode;
      _selected = 0;
      // Strip all leading prefix chars (e.g. `>>foo`) cleanly when tapping a chip.
      var stripped = _query.text.trimLeft();
      while (stripped.isNotEmpty &&
          (stripped[0] == '>' ||
              stripped[0] == '#' ||
              stripped[0] == '?' ||
              stripped[0] == '@')) {
        stripped = stripped.substring(1).trimLeft();
      }
      if (stripped != _query.text) {
        _query.text = stripped;
        _query.selection = TextSelection.collapsed(offset: _query.text.length);
      }
      _refreshDynamicSources(_query.text);
    });
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final parsed = parsePaletteQuery(
      _query.text,
      explicitMode: _selectedMode,
      hasActiveDocument: _hasActiveTab,
    );
    final activeMode = parsed.mode;
    final actions = _getRankedActions(context);
    final safeIdx = actions.isEmpty ? 0 : _selected.clamp(0, actions.length - 1);

    final modeChips = <({PaletteFilterMode mode, String label, String key})>[
      (mode: PaletteFilterMode.all, label: l10n.paletteModeAll, key: 'all'),
      (
        mode: PaletteFilterMode.commands,
        label: l10n.paletteModeActions,
        key: 'commands',
      ),
      if (_hasActiveTab)
        (
          mode: PaletteFilterMode.outline,
          label: l10n.paletteModeOutline,
          key: 'outline',
        ),
      (
        mode: PaletteFilterMode.flashcards,
        label: l10n.paletteModeCards,
        key: 'flashcards',
      ),
      (
        mode: PaletteFilterMode.tasks,
        label: l10n.paletteModeTasks,
        key: 'tasks',
      ),
    ];

    return Dialog(
      key: const ValueKey('command-palette-dialog'),
      backgroundColor: MeowoSurface.cardColor(scheme),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MeowoRadius.lg),
        side: BorderSide(color: MeowoSurface.dividerColor(scheme), width: 0.9),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580, maxHeight: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 10, 6),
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
                        _refreshDynamicSources(value);
                        setState(() => _selected = 0);
                      },
                      onSubmitted: (_) {
                        final current = _getRankedActions(context);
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
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.35,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < modeChips.length; i++) ...[
                        if (i > 0) const SizedBox(width: 6),
                        ChoiceChip(
                          key: ValueKey('palette-mode-${modeChips[i].key}'),
                          label: Text(
                            modeChips[i].label,
                            style: const TextStyle(fontSize: 12),
                          ),
                          selected: activeMode == modeChips[i].mode,
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          showCheckmark: false,
                          onSelected: (_) => _selectMode(modeChips[i].mode),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
            Flexible(
              child: actions.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 32,
                        horizontal: 20,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.search_off_rounded,
                            size: 28,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            l10n.paletteNoMatches,
                            textAlign: TextAlign.center,
                            style: MeowoType.captionStyle(
                              scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      controller: _scroll,
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemCount: actions.length,
                      itemBuilder: (context, index) {
                        final action = actions[index];
                        final isSelected = index == safeIdx;
                        return InkWell(
                          key: ValueKey('palette-item-${action.id}'),
                          onTap: () => _execute(action),
                          onHover: (hovering) {
                            if (hovering && _selected != index) {
                              setState(() => _selected = index);
                            }
                          },
                          child: Container(
                            color: isSelected
                                ? scheme.primaryContainer.withValues(alpha: 0.45)
                                : Colors.transparent,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  action.icon,
                                  size: 19,
                                  color: isSelected
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        action.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodyMedium
                                            ?.copyWith(
                                              fontWeight: isSelected
                                                  ? FontWeight.w600
                                                  : FontWeight.w500,
                                            ),
                                      ),
                                      if (action.subtitle != null &&
                                          action.subtitle!.isNotEmpty)
                                        Text(
                                          action.subtitle!,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: MeowoType.captionStyle(
                                            scheme.onSurfaceVariant,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                if (action.badge != null) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: scheme.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      action.badge!,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: scheme.primary,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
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
