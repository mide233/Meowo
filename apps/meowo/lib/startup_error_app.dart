import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/theme.dart';

/// Minimal, self-contained error screen used before localization and the main
/// application are ready. It intentionally avoids third-party state.
class StartupErrorApp extends StatelessWidget {
  const StartupErrorApp({super.key, required this.error, required this.stack});

  final Object error;
  final StackTrace stack;

  bool get _chinese {
    final code = WidgetsBinding.instance.platformDispatcher.locale.languageCode;
    return code.startsWith('zh');
  }

  @override
  Widget build(BuildContext context) {
    final zh = _chinese;
    final details = '$error\n\n$stack';
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: MeowoTheme.light(),
      darkTheme: MeowoTheme.dark(),
      themeMode: ThemeMode.system,
      home: Scaffold(
        body: Center(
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
                      const Icon(Icons.error_outline, size: 40, color: AppColors.accent),
                      const SizedBox(height: 12),
                      Text(
                        zh ? 'Meowo 无法启动' : 'Meowo could not start',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        zh
                            ? '资料库无法打开。请检查下面的详情，解决问题后重新启动应用。'
                            : 'The library could not be opened. Check the details below, fix the problem, then restart the app.',
                      ),
                      const SizedBox(height: 14),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surfaceContainerLowest,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                        ),
                        child: SelectableText(
                          error.toString(),
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                        ),
                      ),
                      const SizedBox(height: 12),
                      ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: Text(zh ? '技术详情' : 'Technical details'),
                        children: [
                          SelectableText(
                            details,
                            style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Builder(
                          builder: (buttonContext) => FilledButton.icon(
                            onPressed: () async {
                              await Clipboard.setData(ClipboardData(text: details));
                              if (!buttonContext.mounted) return;
                              ScaffoldMessenger.of(buttonContext)
                                ..hideCurrentSnackBar()
                                ..showSnackBar(
                                  SnackBar(content: Text(zh ? '已复制到剪贴板' : 'Copied to clipboard')),
                                );
                            },
                            icon: const Icon(Icons.copy, size: 18),
                            label: Text(zh ? '复制详情' : 'Copy details'),
                          ),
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
