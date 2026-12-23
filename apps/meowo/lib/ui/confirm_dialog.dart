import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'motion.dart';

/// Shows a modal confirmation dialog and returns true only when the confirm
/// action was chosen. Confirmation buttons default to the destructive style;
/// pass [destructive] false for ordinary confirmations.
Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required Widget content,
  required String confirmLabel,
  String? cancelLabel,
  Key? confirmKey,
  bool destructive = true,
}) async {
  final l10n = context.l10n;
  final result = await showMeowoDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: content,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(cancelLabel ?? l10n.cancel),
        ),
        FilledButton(
          key: confirmKey,
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: Theme.of(dialogContext).colorScheme.error,
                  foregroundColor: Theme.of(dialogContext).colorScheme.onError,
                )
              : null,
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result == true;
}
