import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../ui/home_chrome.dart';

PopupMenuItem<String> memoActionMenuItem({
  required String value,
  required IconData icon,
  required String label,
  bool destructive = false,
}) {
  return PopupMenuItem<String>(
    value: value,
    child: MeowoMenuRow(icon: icon, label: label, destructive: destructive),
  );
}

List<PopupMenuEntry<String>> memoManageMenuEntries(AppLocalizations l10n) {
  return [
    memoActionMenuItem(
      value: 'todo',
      icon: Icons.add_task_rounded,
      label: l10n.memoCreateTodo,
    ),
    memoActionMenuItem(
      value: 'promote',
      icon: Icons.note_add_outlined,
      label: l10n.memoPromoteToNote,
    ),
    const PopupMenuDivider(),
    memoActionMenuItem(
      value: 'delete',
      icon: Icons.delete_outline,
      label: l10n.memoDelete,
      destructive: true,
    ),
  ];
}
