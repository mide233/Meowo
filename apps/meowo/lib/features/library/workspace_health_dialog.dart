import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../platform/export_target.dart';
import '../../ui/controls.dart';
import '../../ui/home_chrome.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

/// Opens the local-first Workspace Storage & SQLite Health Diagnostics dialog.
/// Opens as a smooth bottom sheet on narrow phones and a centered dialog on
/// wider screens.
Future<void> showWorkspaceHealthDialog(
  BuildContext context,
  WorkspaceController workspace,
) {
  final isPhone = MediaQuery.sizeOf(context).width < 680;
  if (isPhone) {
    return showMeowoAdaptiveSheet<void>(
      context: context,
      initialChildSize: 0.82,
      minChildSize: 0.5,
      maxChildSize: 0.94,
      enableDrag: false,
      isDismissible: false,
      builder: (sheetContext, scrollController) => _WorkspaceHealthDialog(
        workspace: workspace,
        scrollController: scrollController,
      ),
    );
  }
  return showMeowoDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _WorkspaceHealthDialog(workspace: workspace),
  );
}

class _WorkspaceHealthDialog extends StatefulWidget {
  const _WorkspaceHealthDialog({
    required this.workspace,
    this.scrollController,
  });
  final WorkspaceController workspace;
  final ScrollController? scrollController;

  @override
  State<_WorkspaceHealthDialog> createState() => _WorkspaceHealthDialogState();
}

class _WorkspaceHealthDialogState extends State<_WorkspaceHealthDialog> {
  WorkspaceHealthModel? _health;
  Object? _error;
  bool _loading = true;
  bool _optimizing = false;
  bool _backingUp = false;
  bool _restoring = false;

  bool get _busy => _optimizing || _backingUp || _restoring;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final res = await widget.workspace.repository.getWorkspaceHealthAsync();
      if (!mounted) return;
      setState(() {
        _health = res;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _optimize() async {
    if (_busy || widget.workspace.readOnly) return;
    setState(() => _optimizing = true);
    try {
      final res = await widget.workspace.repository.optimizeWorkspaceAsync();
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              context.l10n.workspaceHealthOptimized(
                _formatBytes(res.reclaimedBytes),
              ),
            ),
          ),
        );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(describeError(context.l10n, e))),
        );
    } finally {
      if (mounted) setState(() => _optimizing = false);
    }
  }

  Future<void> _exportBackup() async {
    if (_busy) return;
    setState(() => _backingUp = true);
    ExportDestination? destination;
    var committed = false;
    try {
      final now = DateTime.now();
      final stamp =
          '${now.year.toString().padLeft(4, '0')}'
          '${now.month.toString().padLeft(2, '0')}'
          '${now.day.toString().padLeft(2, '0')}';
      destination = await chooseExportDestination(
        suggestedName: 'meowo-backup-$stamp.meowo-vault',
        mime: 'application/octet-stream',
      );
      if (destination == null || !mounted) return;
      if (!destination.usesSaf && destination.exists) {
        final confirmed = await showMeowoDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(ctx.l10n.exportOverwriteTitle),
            content: SelectableText(
              ctx.l10n.exportOverwriteBody(destination!.filePath),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(ctx.l10n.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(ctx.l10n.replace),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
      }
      final res = await widget.workspace.repository.exportWorkspaceBackupAsync(
        destination.filePath,
        overwrite: destination.exists || destination.usesSaf,
      );
      await commitExportDestination(destination);
      committed = true;
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              context.l10n.vaultBackupExportSuccess(
                res.documentCount,
                _formatBytes(res.size),
              ),
            ),
          ),
        );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(describeError(context.l10n, e))),
        );
    } finally {
      if (destination != null && !committed) {
        await discardExportDestination(destination);
      }
      if (mounted) setState(() => _backingUp = false);
    }
  }

  Future<void> _restoreBackup() async {
    if (_busy || widget.workspace.readOnly) return;
    setState(() => _restoring = true);
    PickedFile? picked;
    try {
      picked = await pickFileForImport(
        extensions: const ['meowo-vault'],
        mimeTypes: const ['application/octet-stream'],
      );
      if (picked == null || !mounted) return;
      final info = await widget.workspace.repository
          .inspectWorkspaceBackupAsync(picked.path);
      if (!mounted) return;
      if (!info.valid) {
        final detail = info.error;
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                detail != null && detail.isNotEmpty
                    ? '${context.l10n.vaultBackupInvalid} ($detail)'
                    : context.l10n.vaultBackupInvalid,
              ),
            ),
          );
        return;
      }
      final confirmed = await showMeowoDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(ctx.l10n.vaultBackupRestoreTitle),
          content: Text(
            ctx.l10n.vaultBackupRestoreBody(
              info.documentCount,
              _formatBytes(info.totalBytes),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(ctx.l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(ctx.l10n.vaultBackupRestoreConfirm),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final result = await widget.workspace.restoreFromBackup(picked.path);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              context.l10n.vaultBackupRestoreSuccess(result.documentCount),
            ),
          ),
        );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(describeError(context.l10n, e))),
        );
    } finally {
      if (picked != null) {
        await discardPickedFile(picked);
      }
      if (mounted) setState(() => _restoring = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final h = _health;

    final bodyContent = MeowoFadeThrough(
      duration: MeowoMotion.enterFast,
      child: KeyedSubtree(
        key: ValueKey(
          _loading && h == null
              ? 'loading'
              : (_error != null && h == null ? 'error' : 'ready'),
        ),
        child: _loading && h == null
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 28),
                    child: Center(
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : _error != null && h == null
                ? Text(describeError(l10n, _error!))
                : h == null
                ? const SizedBox.shrink()
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: h.ok
                              ? scheme.primaryContainer.withValues(alpha: 0.55)
                              : scheme.errorContainer.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(MeowoRadius.md),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              h.ok
                                  ? Icons.verified_outlined
                                  : Icons.warning_amber_rounded,
                              size: 20,
                              color: h.ok ? scheme.primary : scheme.error,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                h.ok
                                    ? l10n.workspaceHealthOk
                                    : l10n.workspaceHealthIssue,
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!h.ok && h.integrityMessages.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          h.integrityMessages.take(3).join('\n'),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.error),
                        ),
                      ],
                      const SizedBox(height: 14),
                      _StorageBar(health: h),
                      const SizedBox(height: 10),
                      _StatRow(
                        color: scheme.primary,
                        label: '${l10n.workspaceHealthBooks} (${h.booksCount})',
                        value: _formatBytes(h.booksBytes),
                      ),
                      _StatRow(
                        color: scheme.tertiary,
                        label: '${l10n.workspaceHealthNotes} (${h.notesCount})',
                        value: _formatBytes(h.notesBytes),
                      ),
                      _StatRow(
                        color: scheme.secondary,
                        label: l10n.workspaceHealthCatalog,
                        value: _formatBytes(h.catalogBytes),
                      ),
                      if (h.trashCount > 0 || h.orphanDocumentFiles > 0) ...[
                        const SizedBox(height: 4),
                        Text(
                          [
                            if (h.trashCount > 0)
                              '${l10n.trash}: ${h.trashCount}',
                            if (h.orphanDocumentFiles > 0)
                              l10n.workspaceHealthOrphanFiles(
                                h.orphanDocumentFiles,
                              ),
                          ].join(' · '),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                      const Divider(height: 20),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          Chip(
                            visualDensity: VisualDensity.compact,
                            label: Text(
                              '${l10n.backlinksMemos}: ${h.memosCount}',
                              style: const TextStyle(
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                          Chip(
                            visualDensity: VisualDensity.compact,
                            label: Text(
                              '${l10n.backlinksTodos}: ${h.todosCount}',
                              style: const TextStyle(
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const Divider(height: 20),
                      Text(
                        l10n.vaultBackupTitle,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: scheme.onSurfaceVariant,
                            ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.tonalIcon(
                            key: const ValueKey('vault-backup-export-btn'),
                            onPressed: _busy
                                ? null
                                : () => unawaited(_exportBackup()),
                            icon: _backingUp
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.archive_outlined, size: 17),
                            label: Text(l10n.vaultBackupExport),
                          ),
                          if (!widget.workspace.readOnly)
                            OutlinedButton.icon(
                              key: const ValueKey('vault-backup-restore-btn'),
                              onPressed: _busy
                                  ? null
                                  : () => unawaited(_restoreBackup()),
                              icon: _restoring
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.restore_rounded, size: 17),
                              label: Text(l10n.vaultBackupRestore),
                            ),
                        ],
                      ),
                    ],
                  ),
      ),
    );
    final sc = widget.scrollController;
    if (sc != null) {
      return PopScope(
        canPop: !_busy,
        child: KeyedSubtree(
          key: const ValueKey('workspace-health-dialog'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: MeowoDialogHeader(
                        icon: Icons.health_and_safety_outlined,
                        title: l10n.workspaceHealthTitle,
                      ),
                    ),
                    IconButton(
                      tooltip: l10n.close,
                      onPressed: _busy
                          ? null
                          : () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  controller: sc,
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: bodyContent,
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  8,
                  20,
                  14 + MediaQuery.paddingOf(context).bottom,
                ),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (!widget.workspace.readOnly)
                      OutlinedButton.icon(
                        key: const ValueKey('workspace-health-optimize-btn'),
                        onPressed: _busy ? null : () => unawaited(_optimize()),
                        icon: _optimizing
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(
                                Icons.cleaning_services_outlined,
                                size: 17,
                              ),
                        label: Text(l10n.workspaceHealthOptimize),
                      ),
                    FilledButton(
                      onPressed: _busy
                          ? null
                          : () => Navigator.of(context).pop(),
                      child: Text(l10n.close),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        key: const ValueKey('workspace-health-dialog'),
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 12),
        contentPadding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
        actionsPadding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
        title: MeowoDialogHeader(
          icon: Icons.health_and_safety_outlined,
          title: l10n.workspaceHealthTitle,
        ),
        content: SizedBox(width: 420, child: bodyContent),
        actions: [
          if (!widget.workspace.readOnly)
            OutlinedButton.icon(
              key: const ValueKey('workspace-health-optimize-btn'),
              onPressed: _busy ? null : () => unawaited(_optimize()),
              icon: _optimizing
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cleaning_services_outlined, size: 17),
              label: Text(l10n.workspaceHealthOptimize),
            ),
          FilledButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(l10n.close),
          ),
        ],
      ),
    );
  }
}

class _StorageBar extends StatelessWidget {
  const _StorageBar({required this.health});
  final WorkspaceHealthModel health;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final total = health.totalBytes <= 0 ? 1 : health.totalBytes;
    final bFrac = (health.booksBytes / total).clamp(0.0, 1.0);
    final nFrac = (health.notesBytes / total).clamp(0.0, 1.0);
    final cFrac = (health.catalogBytes / total).clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: Container(
        height: 10,
        color: scheme.brightness == Brightness.dark
            ? MeowoSurface.floatingTileColor(scheme)
            : MeowoSurface.blockColor(scheme),
        child: Row(
          children: [
            if (bFrac > 0)
              Flexible(
                flex: (bFrac * 1000).round().clamp(1, 1000),
                child: Container(color: scheme.primary),
              ),
            if (nFrac > 0)
              Flexible(
                flex: (nFrac * 1000).round().clamp(1, 1000),
                child: Container(color: scheme.tertiary),
              ),
            if (cFrac > 0)
              Flexible(
                flex: (cFrac * 1000).round().clamp(1, 1000),
                child: Container(color: scheme.secondary),
              ),
          ],
        ),
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow({
    required this.color,
    required this.label,
    required this.value,
  });

  final Color color;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
