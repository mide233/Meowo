import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/workspace_controller.dart';
import '../../l10n/l10n.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import 'focus_timer.dart';
import 'knowledge_digest_screen.dart';
import 'knowledge_graph_screen.dart';
import 'study_insights_screen.dart';
import 'study_review_screen.dart';

enum StudyWorkspaceTab { review, insights, digest, graph }

/// Unified quiet Study Center consolidating Flashcards, Reading/Study Insights,
/// Knowledge Digest & #Tags, and Knowledge Graph under a single serene entry.
class StudyWorkspaceScreen extends StatefulWidget {
  const StudyWorkspaceScreen({
    super.key,
    required this.workspace,
    this.initialTab = StudyWorkspaceTab.review,
  });

  final WorkspaceController workspace;
  final StudyWorkspaceTab initialTab;

  @override
  State<StudyWorkspaceScreen> createState() => _StudyWorkspaceScreenState();
}

class _StudyWorkspaceScreenState extends State<StudyWorkspaceScreen> {
  late StudyWorkspaceTab _tab;
  final Set<StudyWorkspaceTab> _visited = {};

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab;
    _visited.add(_tab);
  }

  void _select(StudyWorkspaceTab next) {
    if (_tab == next) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _tab = next;
      _visited.add(next);
    });
  }

  Widget _buildTabBody(StudyWorkspaceTab tab) {
    if (!_visited.contains(tab)) return const SizedBox.shrink();
    return switch (tab) {
      StudyWorkspaceTab.review => StudyReviewScreen(workspace: widget.workspace),
      StudyWorkspaceTab.insights => StudyInsightsScreen(
        workspace: widget.workspace,
      ),
      StudyWorkspaceTab.digest => KnowledgeDigestScreen(
        workspace: widget.workspace,
      ),
      StudyWorkspaceTab.graph => KnowledgeGraphScreen(
        workspace: widget.workspace,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 820;

    final items = [
      (
        tab: StudyWorkspaceTab.review,
        icon: Icons.style_outlined,
        activeIcon: Icons.style,
        label: l10n.backlinksFlashcards,
      ),
      (
        tab: StudyWorkspaceTab.insights,
        icon: Icons.insights_outlined,
        activeIcon: Icons.insights_rounded,
        label: l10n.insightsCockpitTitle,
      ),
      (
        tab: StudyWorkspaceTab.digest,
        icon: Icons.auto_awesome_outlined,
        activeIcon: Icons.auto_awesome,
        label: l10n.digestCockpitTitle,
      ),
      (
        tab: StudyWorkspaceTab.graph,
        icon: Icons.hub_outlined,
        activeIcon: Icons.hub,
        label: l10n.knowledgeGraphTitle,
      ),
    ];

    final content = IndexedStack(
      index: _tab.index,
      children: [for (final item in items) _buildTabBody(item.tab)],
    );

    if (wide) {
      return Scaffold(
        key: const ValueKey('study-workspace-screen'),
        backgroundColor: MeowoSurface.pageColor(scheme),
        body: Row(
          children: [
            Container(
              width: 212,
              color: MeowoSurface.chromeColor(scheme),
              child: SafeArea(
                right: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 14, 12, 18),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: MaterialLocalizations.of(
                              context,
                            ).backButtonTooltip,
                            visualDensity: VisualDensity.compact,
                            onPressed: () => Navigator.of(context).maybePop(),
                            icon: const Icon(Icons.arrow_back_rounded, size: 20),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              l10n.studyHubTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final item in items) ...[
                            _StudyNavRow(
                              key: ValueKey('study-tab-${item.tab.name}'),
                              icon: _tab == item.tab
                                  ? item.activeIcon
                                  : item.icon,
                              label: item.label,
                              selected: _tab == item.tab,
                              onTap: () => _select(item.tab),
                            ),
                            const SizedBox(height: 4),
                          ],
                        ],
                      ),
                    ),
                    const Spacer(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                      child: Row(
                        children: [
                          FocusTimerPill(timer: widget.workspace.focusTimer),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              l10n.focusTimerTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MeowoType.captionStyle(
                                scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Theme(
                data: Theme.of(context).copyWith(
                  actionIconTheme: ActionIconThemeData(
                    backButtonIconBuilder: (_) => const SizedBox.shrink(),
                  ),
                ),
                child: content,
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      key: const ValueKey('study-workspace-screen'),
      backgroundColor: MeowoSurface.pageColor(scheme),
      body: content,
      bottomNavigationBar: NavigationBar(
        height: 64,
        selectedIndex: _tab.index,
        backgroundColor: MeowoSurface.chromeColor(scheme),
        elevation: 0,
        onDestinationSelected: (idx) => _select(StudyWorkspaceTab.values[idx]),
        destinations: [
          for (final item in items)
            NavigationDestination(
              icon: Icon(item.icon, size: 20),
              selectedIcon: Icon(item.activeIcon, size: 20),
              label: item.label,
            ),
        ],
      ),
    );
  }
}

class _StudyNavRow extends StatelessWidget {
  const _StudyNavRow({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? scheme.secondaryContainer.withValues(alpha: 0.72)
          : Colors.transparent,
      shape: MeowoSurface.superellipse(10),
      child: InkWell(
        customBorder: MeowoSurface.superellipse(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(
                icon,
                size: 18,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected
                        ? scheme.onSecondaryContainer
                        : scheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
