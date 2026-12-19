import 'generated/app_localizations.dart';

/// Returns a grammatically correct document count label for [count].
String docCountText(AppLocalizations l10n, int count) =>
    count == 1 ? l10n.oneDocument : l10n.docCount(count);

/// Returns a grammatically correct page count label for [count].
String pageCountText(AppLocalizations l10n, int count) =>
    count == 1 ? l10n.onePage : l10n.pageCount(count);
