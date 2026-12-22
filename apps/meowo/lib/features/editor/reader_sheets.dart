import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../l10n/count_text.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../ui/controls.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import '../../ui/text_limits.dart';
import '../study/image_occlusion_card.dart';
import 'book_mindmap_synthesizer.dart';
import 'bookmarks_markdown.dart';
import 'editor_controller.dart';
import 'highlight_harvest.dart';
import 'reader_ui.dart';
import 'study_dialogs.dart';

part 'book_search_sheet.dart';
part 'outline_sheet.dart';
part 'page_text_sheet.dart';
part 'bookmarks_sheet.dart';
part 'annotations_index_sheet.dart';

double _sheetHeight(BuildContext context, {double fraction = 0.88}) {
  final media = MediaQuery.of(context);
  final available = (media.size.height - media.viewInsets.bottom - media.padding.top)
      .clamp(220.0, media.size.height)
      .toDouble();
  return available * fraction;
}

Widget _sheetHeader(
  BuildContext context, {
  required IconData icon,
  required String title,
  Key? titleKey,
}) {
  final l10n = context.l10n;
  final scheme = Theme.of(context).colorScheme;
  return Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
    child: Row(
      children: [
        Icon(icon, color: scheme.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            key: titleKey,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        IconButton(
          tooltip: l10n.close,
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close),
        ),
      ],
    ),
  );
}

Widget _centeredState({
  required IconData icon,
  required String title,
  required String body,
  Color? iconColor,
  Widget? action,
}) {
  return Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 44, color: iconColor),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          if (body.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              body,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13),
            ),
          ],
          if (action != null) ...[
            const SizedBox(height: 14),
            action,
          ],
        ],
      ),
    ),
  );
}
