import 'package:flutter/material.dart';

import '../app/workspace_controller.dart';
import '../l10n/l10n.dart';
import 'motion.dart';
import 'tokens.dart';

/// Shared Meowo brand mark used consistently across Library, To Do, Memos,
/// drawers, and sidebars.
class MeowoLogo extends StatelessWidget {
  const MeowoLogo({super.key, this.size = 38});

  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      child: Icon(
        Icons.pets,
        color: scheme.onPrimaryContainer,
        size: size * 0.55,
      ),
    );
  }
}

/// Unified narrow-screen home top bar shared by Library, To Do, and Memos so
/// switching bottom tabs keeps the exact same brand rhythm, height, margins,
/// drawer affordance, and settings entry point.
class MeowoHomeTopBar extends StatelessWidget {
  const MeowoHomeTopBar({
    super.key,
    required this.workspace,
    this.onOpenDrawer,
    this.drawerButtonKey,
    this.trailingActions = const [],
  });

  final WorkspaceController workspace;
  final VoidCallback? onOpenDrawer;
  final Key? drawerButtonKey;
  final List<Widget> trailingActions;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
      child: Row(
        children: [
          if (onOpenDrawer != null) ...[
            IconButton(
              key: drawerButtonKey,
              tooltip: MaterialLocalizations.of(context).openAppDrawerTooltip,
              onPressed: onOpenDrawer,
              icon: const Icon(Icons.menu),
            ),
            const SizedBox(width: 2),
          ] else
            const SizedBox(width: 8),
          const MeowoLogo(size: 32),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              l10n.appTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          ...trailingActions,
          IconButton(
            tooltip: l10n.settings,
            onPressed: () => showMeowoSettingsDialog(context, workspace),
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
    );
  }
}

/// Unified read-only workspace warning strip.
class MeowoReadOnlyBanner extends StatelessWidget {
  const MeowoReadOnlyBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Icon(
              Icons.lock_outline,
              size: MeowoIconSize.xs,
              color: scheme.onTertiaryContainer,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                l10n.readOnlySessionBody,
                style: MeowoType.captionStyle(scheme.onTertiaryContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Unified bottom-sheet drag handle bar used across Todo/Memo modals.
class MeowoSheetHandle extends StatelessWidget {
  const MeowoSheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Container(
        margin: const EdgeInsets.only(top: 10, bottom: 4),
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: scheme.onSurfaceVariant.withValues(alpha: 0.28),
          borderRadius: BorderRadius.circular(MeowoRadius.pill),
        ),
      ),
    );
  }
}

/// Shared Settings dialog accessible identically from Library, To Do, and Memos.
Future<void> showMeowoSettingsDialog(
  BuildContext context,
  WorkspaceController workspace,
) async {
  await showMeowoDialog<void>(
    context: context,
    builder: (dialogContext) => ListenableBuilder(
      listenable: workspace,
      builder: (dialogContext, _) {
        final l10n = dialogContext.l10n;
        final scheme = Theme.of(dialogContext).colorScheme;
        final localeCode = workspace.locale?.languageCode ?? 'system';
        return AlertDialog(
          title: Text(l10n.settings),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    l10n.settingsLanguage,
                    style: Theme.of(dialogContext).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        label: Text(l10n.languageSystem),
                        selected: localeCode == 'system',
                        onSelected: (_) => workspace.setLocale(null),
                      ),
                      ChoiceChip(
                        label: Text(l10n.languageChinese),
                        selected: localeCode == 'zh',
                        onSelected: (_) => workspace.setLocale('zh'),
                      ),
                      ChoiceChip(
                        label: Text(l10n.languageEnglish),
                        selected: localeCode == 'en',
                        onSelected: (_) => workspace.setLocale('en'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    l10n.settingsTheme,
                    style: Theme.of(dialogContext).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        label: Text(l10n.themeSystem),
                        selected: workspace.themeMode == ThemeMode.system,
                        onSelected: (_) =>
                            workspace.setThemeMode(ThemeMode.system),
                      ),
                      ChoiceChip(
                        label: Text(l10n.themeLight),
                        selected: workspace.themeMode == ThemeMode.light,
                        onSelected: (_) =>
                            workspace.setThemeMode(ThemeMode.light),
                      ),
                      ChoiceChip(
                        label: Text(l10n.themeDark),
                        selected: workspace.themeMode == ThemeMode.dark,
                        onSelected: (_) =>
                            workspace.setThemeMode(ThemeMode.dark),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    l10n.settingsStorage,
                    style: Theme.of(dialogContext).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    workspace.libraryRoot,
                    style: MeowoType.captionStyle(scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '${l10n.settingsVersion} · ${workspace.info.version}',
                    style: MeowoType.captionStyle(scheme.onSurfaceVariant),
                  ),
                  if (workspace.readOnly) ...[
                    const SizedBox(height: 14),
                    Text(
                      l10n.readOnlySessionBody,
                      style: MeowoType.captionStyle(scheme.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(l10n.close),
            ),
          ],
        );
      },
    ),
  );
}
