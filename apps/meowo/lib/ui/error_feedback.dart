import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/error_text.dart';
import '../l10n/l10n.dart';
import 'motion.dart';

/// Shows a plain themed SnackBar when a [ScaffoldMessenger] is available.
///
/// Use for general status notices and non-container error text; for errors
/// styled with `colorScheme.errorContainer`, use [showErrorSnackBar].
void showPlainSnackBar(BuildContext context, String message) {
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Formats [error] with [describeError] and shows it via [showPlainSnackBar].
void showPlainErrorSnackBar(BuildContext context, Object error) {
  if (!context.mounted) return;
  showPlainSnackBar(context, describeError(context.l10n, error));
}

/// Shows an error SnackBar with a foreground color that matches the custom
/// error container background in both light and dark themes.
void showErrorSnackBar(BuildContext context, String message) {
  if (!context.mounted) return;
  final scheme = Theme.of(context).colorScheme;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        backgroundColor: scheme.errorContainer,
        content: Text(message, style: TextStyle(color: scheme.onErrorContainer)),
      ),
    );
}

/// Shows a simple modal message dialog. Useful above bottom sheets where a
/// SnackBar attached to the underlying Scaffold would be hidden.
Future<void> showMessageDialog(BuildContext context, String message) {
  return showMeowoDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () {
            if (ModalRoute.of(dialogContext)?.isCurrent ?? false) {
              Navigator.pop(dialogContext);
            }
          },
          child: Text(dialogContext.l10n.close),
        ),
      ],
    ),
  );
}

/// Runs an action and reports any failure through [showPlainErrorSnackBar].
Future<void> guardWithErrorSnackBar(
  BuildContext context,
  FutureOr<void> Function() action,
) async {
  try {
    await action();
  } catch (error) {
    if (!context.mounted) return;
    showPlainErrorSnackBar(context, error);
  }
}
