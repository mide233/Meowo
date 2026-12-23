import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'data/library_recovery.dart';
import 'platform/export_target.dart';
import 'ui/surfaces.dart';
import 'ui/theme.dart';

/// Minimal, self-contained error screen used when the library cannot be opened
/// before localization and the main application are ready.
class StartupErrorApp extends StatelessWidget {
  const StartupErrorApp({
    super.key,
    required this.error,
    required this.stack,
    this.libraryPath,
    this.onRetryStartup,
  });

  final Object error;
  final StackTrace stack;
  final String? libraryPath;
  final Future<void> Function()? onRetryStartup;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: MeowoTheme.light(),
      darkTheme: MeowoTheme.dark(),
      themeMode: ThemeMode.system,
      builder: (context, child) {
        final brightness = Theme.of(context).brightness;
        final overlay = brightness == Brightness.dark
            ? SystemUiOverlayStyle.light.copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
                systemNavigationBarDividerColor: Colors.transparent,
              )
            : SystemUiOverlayStyle.dark.copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
                systemNavigationBarDividerColor: Colors.transparent,
              );
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlay,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: _StartupErrorScreen(
        error: error,
        stack: stack,
        libraryPath: libraryPath,
        onRetryStartup: onRetryStartup,
      ),
    );
  }
}

class _StartupErrorScreen extends StatefulWidget {
  const _StartupErrorScreen({
    required this.error,
    required this.stack,
    this.libraryPath,
    this.onRetryStartup,
  });

  final Object error;
  final StackTrace stack;
  final String? libraryPath;
  final Future<void> Function()? onRetryStartup;

  @override
  State<_StartupErrorScreen> createState() => _StartupErrorScreenState();
}

class _StartupErrorScreenState extends State<_StartupErrorScreen> {
  bool _busy = false;

  bool get _chinese {
    final code = WidgetsBinding.instance.platformDispatcher.locale.languageCode;
    return code.startsWith('zh');
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    final scheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          backgroundColor: isError ? scheme.errorContainer : null,
          content: Text(
            message,
            style: isError ? TextStyle(color: scheme.onErrorContainer) : null,
          ),
        ),
      );
  }

  Future<void> _exportData() async {
    final path = widget.libraryPath;
    if (path == null || _busy) return;
    final zh = _chinese;
    setState(() => _busy = true);
    ExportDestination? dest;
    var committed = false;
    try {
      final now = DateTime.now();
      final stamp =
          '${now.year.toString().padLeft(4, '0')}'
          '${now.month.toString().padLeft(2, '0')}'
          '${now.day.toString().padLeft(2, '0')}-'
          '${now.hour.toString().padLeft(2, '0')}'
          '${now.minute.toString().padLeft(2, '0')}';
      dest = await chooseExportDestination(
        suggestedName: 'meowo-library-backup-$stamp.tar.gz',
        mime: 'application/gzip',
      );
      if (dest == null) return;
      final count = await exportLibraryDirectoryToTarGz(
        libraryPath: path,
        targetPath: dest.filePath,
      );
      if (count == 0) {
        await discardExportDestination(dest);
        committed = true;
        _showSnack(zh ? '没有可导出的资料库文件' : 'No library files to export');
        return;
      }
      await commitExportDestination(dest);
      committed = true;
      _showSnack(
        zh
            ? '已导出数据备份：${dest.userVisiblePath}'
            : 'Data backup exported: ${dest.userVisiblePath}',
      );
    } catch (error) {
      _showSnack(
        zh ? '导出失败：$error' : 'Export failed: $error',
        isError: true,
      );
    } finally {
      if (dest != null && !committed) {
        await discardExportDestination(dest);
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmAndClearData() async {
    final path = widget.libraryPath;
    if (path == null || _busy) return;
    final zh = _chinese;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final scheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          key: const ValueKey('startup-error-clear-dialog'),
          title: Text(zh ? '清空本地资料库？' : 'Clear local library?'),
          content: Text(
            zh
                ? '这将永久删除本地资料库文件夹中的所有笔记、书籍和设置，建议先点击“导出数据”备份。确定继续吗？'
                : 'This permanently deletes all notes, books, and settings in the local library folder. Consider exporting a backup first. Continue?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              key: const ValueKey('startup-error-clear-confirm'),
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(zh ? '确认清空' : 'Clear data'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await clearLibraryDirectory(path);
      final retry = widget.onRetryStartup;
      if (retry != null) {
        await retry();
      } else {
        _showSnack(
          zh
              ? '本地资料库已清空，请重新启动应用'
              : 'Local library cleared. Please restart the app.',
        );
      }
    } catch (error) {
      _showSnack(
        zh ? '清空失败：$error' : 'Clear failed: $error',
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final zh = _chinese;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final details = '${widget.error}\n\n${widget.stack}';
    final hasLibrary = widget.libraryPath != null;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: scheme.errorContainer.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          Icons.error_outline,
                          size: 28,
                          color: scheme.error,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        zh ? 'Meowo 无法启动' : 'Meowo could not start',
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        zh
                            ? '资料库无法打开。你可以先导出数据备份，或清空本地资料库后重新启动。'
                            : 'The library could not be opened. You can export a data backup first, or clear the local library and restart.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        key: const ValueKey('startup-error-box'),
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: MeowoSurface.blockColor(scheme),
                          borderRadius: BorderRadius.circular(12),
                          border: MeowoSurface.hairlineBorder(context),
                        ),
                        child: SelectableText(
                          widget.error.toString(),
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Theme(
                        data: theme.copyWith(dividerColor: Colors.transparent),
                        child: ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          shape: const Border(),
                          collapsedShape: const Border(),
                          iconColor: scheme.onSurfaceVariant,
                          collapsedIconColor: scheme.onSurfaceVariant,
                          title: Text(
                            zh ? '技术详情' : 'Technical details',
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: scheme.onSurface,
                            ),
                          ),
                          children: [
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: MeowoSurface.blockColor(scheme),
                                borderRadius: BorderRadius.circular(12),
                                border: MeowoSurface.hairlineBorder(context),
                              ),
                              child: SelectableText(
                                details,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 11,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_busy) ...[
                        const SizedBox(height: 10),
                        const LinearProgressIndicator(),
                      ],
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.end,
                          children: [
                            if (hasLibrary) ...[
                              OutlinedButton.icon(
                                key: const ValueKey('startup-error-clear'),
                                onPressed: _busy ? null : _confirmAndClearData,
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: scheme.error,
                                  side: BorderSide(
                                    color: scheme.error.withValues(alpha: 0.45),
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                ),
                                label: Text(zh ? '清空数据' : 'Clear data'),
                              ),
                              OutlinedButton.icon(
                                key: const ValueKey('startup-error-export'),
                                onPressed: _busy ? null : _exportData,
                                icon: const Icon(
                                  Icons.archive_outlined,
                                  size: 18,
                                ),
                                label: Text(zh ? '导出数据' : 'Export data'),
                              ),
                            ],
                            FilledButton.icon(
                              key: const ValueKey('startup-error-copy'),
                              onPressed: _busy
                                  ? null
                                  : () async {
                                      await Clipboard.setData(
                                        ClipboardData(text: details),
                                      );
                                      _showSnack(
                                        zh
                                            ? '已复制到剪贴板'
                                            : 'Copied to clipboard',
                                      );
                                    },
                              icon: const Icon(Icons.copy, size: 18),
                              label: Text(zh ? '复制详情' : 'Copy details'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
