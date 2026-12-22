import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/workspace_controller.dart';
import '../core/models.dart';
import '../features/library/library_screen.dart';
import '../features/study/focus_timer.dart';
import '../features/study/study_workspace_screen.dart';
import '../features/todo/todo_controller.dart';
import '../l10n/l10n.dart';
import 'controls.dart';
import 'home_chrome.dart';
import 'input_dialog.dart';
import 'motion.dart';
import 'surfaces.dart';
import 'tokens.dart';

/// Serene, uncluttered wide-screen workspace sidebar (Quiet MD3):
/// - Top: Brand mark (Focus timer only appears when actively running!)
/// - Primary switcher: Animated sliding pill `[ Library | To Do | Memos ]`
/// - Middle: Generously spaced contextual navigation for the active section
/// - Bottom: Just 2 monochrome utility rows (`Study Center` + `Settings`)
///   separated by breathing space rather than noisy colorful tiles or lines.
class HomeUnifiedSidebar extends StatelessWidget {
  const HomeUnifiedSidebar({
    super.key,
    required this.workspace,
    required this.section,
    required this.onSelectSection,
  });

  static const double expandedWidth = 248.0;

  final WorkspaceController workspace;
  final HomeSection section;
  final ValueChanged<HomeSection> onSelectSection;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduced = MeowoMotion.reduce(context);

    return Container(
      key: const ValueKey('home-unified-sidebar'),
      width: expandedWidth,
      color: MeowoSurface.chromeColor(scheme),
      child: Material(
        color: Colors.transparent,
        child: SafeArea(
          right: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildBrandHeader(context),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 14),
                child: _PrimarySectionSwitcher(
                  section: section,
                  onSelected: onSelectSection,
                ),
              ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: reduced
                      ? Duration.zero
                      : const Duration(milliseconds: 160),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  child: KeyedSubtree(
                    key: ValueKey('unified-ctx-${section.name}'),
                    child: switch (section) {
                      HomeSection.library => LibraryLocationList(
                        workspace: workspace,
                        onChanged: () {},
                      ),
                      HomeSection.todo => _TodoContextPane(
                        workspace: workspace,
                      ),
                      HomeSection.memo => _MemoContextPane(
                        workspace: workspace,
                      ),
                    },
                  ),
                ),
              ),
              _buildQuietFooter(context, scheme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBrandHeader(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 14, 12),
      child: Row(
        children: [
          const MeowoLogo(size: 32),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              l10n.appTitle,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          // Show Focus Timer ONLY when actively running or finished — zero idle clutter!
          ListenableBuilder(
            listenable: workspace.focusTimer,
            builder: (context, _) {
              final ft = workspace.focusTimer;
              if (!ft.isActive && !ft.completed) {
                return const SizedBox.shrink();
              }
              return FocusTimerPill(timer: ft);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildQuietFooter(BuildContext context, ColorScheme scheme) {
    final l10n = context.l10n;

    void openStudyCenter() {
      FocusManager.instance.primaryFocus?.unfocus();
      unawaited(HapticFeedback.selectionClick());
      unawaited(
        Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => StudyWorkspaceScreen(workspace: workspace),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _SidebarRow(
            key: const ValueKey('library-study-sidebar-btn'),
            icon: Icons.school_outlined,
            activeIcon: Icons.school,
            label: l10n.studyHubTitle,
            count: 0,
            selected: false,
            height: 40,
            onTap: openStudyCenter,
          ),
          const SizedBox(height: 2),
          _SidebarRow(
            key: const ValueKey('home-unified-settings-btn'),
            icon: Icons.settings_outlined,
            activeIcon: Icons.settings,
            label: l10n.settings,
            count: 0,
            selected: false,
            height: 40,
            onTap: () => showMeowoSettingsDialog(context, workspace),
          ),
        ],
      ),
    );
  }
}

/// Animated sliding-pill primary section switcher (`Library | To Do | Memos`).
class _PrimarySectionSwitcher extends StatelessWidget {
  const _PrimarySectionSwitcher({
    required this.section,
    required this.onSelected,
  });

  final HomeSection section;
  final ValueChanged<HomeSection> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final reduced = MeowoMotion.reduce(context);
    final items = [
      (section: HomeSection.library, label: l10n.navLibrary),
      (section: HomeSection.todo, label: l10n.navTodo),
      (section: HomeSection.memo, label: l10n.navMemo),
    ];

    final alignmentX = -1.0 + section.index * 1.0;

    return Container(
      key: const ValueKey('home-nav-rail'),
      height: 36,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            alignment: Alignment(alignmentX, 0),
            duration: reduced ? Duration.zero : const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            child: FractionallySizedBox(
              widthFactor: 1 / 3,
              heightFactor: 1.0,
              child: Container(
                decoration: BoxDecoration(
                  color: MeowoSurface.cardColor(scheme),
                  borderRadius: BorderRadius.circular(7),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (final item in items)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: section == item.section,
                    label: item.label,
                    child: InkWell(
                      key: ValueKey('home-section-${item.section.name}'),
                      borderRadius: BorderRadius.circular(7),
                      onTap: () {
                        if (section == item.section) return;
                        unawaited(HapticFeedback.selectionClick());
                        onSelected(item.section);
                      },
                      child: Center(
                        child: Text(
                          item.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(
                                fontWeight: section == item.section
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: section == item.section
                                    ? scheme.onSurface
                                    : scheme.onSurfaceVariant,
                              ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Contextual middle sidebar pane for `HomeSection.todo`.
class _TodoContextPane extends StatelessWidget {
  const _TodoContextPane({required this.workspace});

  final WorkspaceController workspace;

  @override
  Widget build(BuildContext context) {
    final todo = workspace.todoController;
    return ListenableBuilder(
      listenable: todo,
      builder: (context, _) {
        final l10n = context.l10n;
        final scheme = Theme.of(context).colorScheme;
        final counts = todo.counts;
        const double stride = MeowoControl.sidebarRowHeight;
        final selectedIdx = todo.showEmbeddedTasks
            ? 5
            : switch (todo.filter) {
                TodoSmartFilter.myDay => 0,
                TodoSmartFilter.important => 1,
                TodoSmartFilter.planned => 2,
                TodoSmartFilter.all => 3,
                TodoSmartFilter.tasks => 4,
                TodoSmartFilter.list => -1,
              };

        return ListView(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          children: [
            Stack(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _SidebarRow(
                      icon: Icons.wb_sunny_outlined,
                      activeIcon: Icons.wb_sunny,
                      label: l10n.todoMyDay,
                      count: counts.myDay,
                      selected: selectedIdx == 0,
                      height: stride,
                      onTap: () => todo.selectSmartFilter(TodoSmartFilter.myDay),
                    ),
                    _SidebarRow(
                      icon: Icons.star_outline,
                      activeIcon: Icons.star,
                      label: l10n.todoImportant,
                      count: counts.important,
                      selected: selectedIdx == 1,
                      height: stride,
                      onTap: () =>
                          todo.selectSmartFilter(TodoSmartFilter.important),
                    ),
                    _SidebarRow(
                      icon: Icons.calendar_today_outlined,
                      activeIcon: Icons.calendar_today,
                      label: l10n.todoPlanned,
                      count: counts.planned,
                      selected: selectedIdx == 2,
                      height: stride,
                      onTap: () =>
                          todo.selectSmartFilter(TodoSmartFilter.planned),
                    ),
                    _SidebarRow(
                      icon: Icons.all_inbox_outlined,
                      activeIcon: Icons.all_inbox,
                      label: l10n.todoAll,
                      count: counts.all,
                      selected: selectedIdx == 3,
                      height: stride,
                      onTap: () => todo.selectSmartFilter(TodoSmartFilter.all),
                    ),
                    _SidebarRow(
                      icon: Icons.home_outlined,
                      activeIcon: Icons.home,
                      label: l10n.todoTasks,
                      count: counts.tasks,
                      selected: selectedIdx == 4,
                      height: stride,
                      onTap: () =>
                          todo.selectSmartFilter(TodoSmartFilter.tasks),
                    ),
                    _SidebarRow(
                      icon: Icons.checklist_rtl_outlined,
                      activeIcon: Icons.checklist_rtl_rounded,
                      label: l10n.todoFromNotes,
                      count: 0,
                      selected: selectedIdx == 5,
                      height: stride,
                      onTap: () => todo.setShowEmbeddedTasks(true),
                    ),
                  ],
                ),
                MeowoSidebarIndicator(
                  selectedIndex: selectedIdx,
                  stride: stride,
                  startInset: 0,
                  indicatorWidth: 3.0,
                  indicatorHeight: 18.0,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    l10n.todoLists,
                    style: MeowoType.captionStyle(
                      scheme.onSurfaceVariant,
                      weight: FontWeight.w600,
                    ),
                  ),
                ),
                if (!todo.readOnly)
                  IconButton(
                    tooltip: l10n.todoNewList,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    onPressed: () => unawaited(_createList(context, todo)),
                  ),
              ],
            ),
            for (final list in todo.lists)
              _SidebarRow(
                icon: Icons.list_rounded,
                activeIcon: Icons.list_rounded,
                iconColor: list.color != null ? Color(list.color!) : null,
                label: list.name,
                count: list.activeCount,
                selected:
                    !todo.showEmbeddedTasks &&
                    todo.filter == TodoSmartFilter.list &&
                    todo.selectedListId == list.id,
                height: stride,
                onTap: () => todo.selectList(list.id),
              ),
          ],
        );
      },
    );
  }

  Future<void> _createList(BuildContext context, TodoController todo) async {
    final l10n = context.l10n;
    final name = await showTextInputDialog(
      context,
      title: l10n.todoNewList,
      labelText: l10n.titleLabel,
      maxLength: 80,
      maxUtf8Bytes: 160,
      emptyErrorText: l10n.titleRequired,
    );
    if (name == null || name.trim().isEmpty) return;
    todo.createList(name: name.trim());
  }
}

/// Contextual middle sidebar pane for `HomeSection.memo` (All / Pinned + `#Tags`).
class _MemoContextPane extends StatelessWidget {
  const _MemoContextPane({required this.workspace});

  final WorkspaceController workspace;

  @override
  Widget build(BuildContext context) {
    final memo = workspace.memoController;
    return ListenableBuilder(
      listenable: memo,
      builder: (context, _) {
        final l10n = context.l10n;
        final scheme = Theme.of(context).colorScheme;
        const double stride = MeowoControl.sidebarRowHeight;
        final primaryIdx = memo.selectedTag != null
            ? -1
            : (memo.pinnedOnly ? 1 : 0);

        return ListView(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          children: [
            Stack(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _SidebarRow(
                      icon: Icons.chat_bubble_outline_rounded,
                      activeIcon: Icons.chat_bubble_rounded,
                      label: l10n.navMemo,
                      count: memo.total,
                      selected: primaryIdx == 0,
                      height: stride,
                      onTap: () {
                        memo.setTag(null);
                        memo.setPinnedOnly(false);
                      },
                    ),
                    _SidebarRow(
                      icon: Icons.push_pin_outlined,
                      activeIcon: Icons.push_pin_rounded,
                      label: l10n.memoPinnedOnly,
                      count: 0,
                      selected: primaryIdx == 1,
                      height: stride,
                      onTap: () {
                        memo.setTag(null);
                        memo.setPinnedOnly(true);
                      },
                    ),
                  ],
                ),
                MeowoSidebarIndicator(
                  selectedIndex: primaryIdx,
                  stride: stride,
                  startInset: 0,
                  indicatorWidth: 3.0,
                  indicatorHeight: 18.0,
                ),
              ],
            ),
            if (memo.tags.isNotEmpty) ...[
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                child: Text(
                  '# Tags',
                  style: MeowoType.captionStyle(
                    scheme.onSurfaceVariant,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
              for (final tag in memo.tags)
                _SidebarRow(
                  icon: Icons.tag_rounded,
                  activeIcon: Icons.tag_rounded,
                  label: '#${tag.tag}',
                  count: tag.count,
                  selected: memo.selectedTag == tag.tag,
                  height: stride,
                  onTap: () {
                    memo.setTag(memo.selectedTag == tag.tag ? null : tag.tag);
                  },
                ),
            ],
          ],
        );
      },
    );
  }
}

class _SidebarRow extends StatelessWidget {
  const _SidebarRow({
    super.key,
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.count,
    required this.selected,
    required this.height,
    required this.onTap,
    this.iconColor,
  });

  final IconData icon;
  final IconData activeIcon;
  final Color? iconColor;
  final String label;
  final int count;
  final bool selected;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = selected ? scheme.onSecondaryContainer : scheme.onSurface;
    return SizedBox(
      height: height,
      child: Material(
        color: selected
            ? scheme.secondaryContainer.withValues(alpha: 0.72)
            : Colors.transparent,
        shape: MeowoSurface.superellipse(10),
        child: InkWell(
          customBorder: MeowoSurface.superellipse(10),
          onTap: () {
            unawaited(HapticFeedback.selectionClick());
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                Icon(
                  selected ? activeIcon : icon,
                  size: 18,
                  color: iconColor ??
                      (selected ? scheme.primary : scheme.onSurfaceVariant),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                      color: fg,
                    ),
                  ),
                ),
                if (count > 0)
                  Text(
                    '$count',
                    style: MeowoType.captionStyle(
                      selected
                          ? scheme.onSecondaryContainer
                          : scheme.onSurfaceVariant,
                      tabularFigures: true,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
