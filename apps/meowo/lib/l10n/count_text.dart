import 'generated/app_localizations.dart';

/// Returns a grammatically correct document count label for [count].
String docCountText(AppLocalizations l10n, int count) =>
    count == 1 ? l10n.oneDocument : l10n.docCount(count);

/// Returns a grammatically correct page count label for [count].
String pageCountText(AppLocalizations l10n, int count) =>
    count == 1 ? l10n.onePage : l10n.pageCount(count);

/// Returns a grammatically correct search result count label for [count].
String searchMatchCountText(AppLocalizations l10n, int count) =>
    count == 1 ? l10n.oneSearchMatch : l10n.searchResultsCount(count);

/// Returns a grammatically correct annotation count label for [count].
String annotationCountText(AppLocalizations l10n, int count) =>
    count == 1 ? l10n.oneAnnotation : l10n.annotationsCount(count);

/// Returns a grammatically correct memo count label for [count].
String memoCountText(AppLocalizations l10n, int count) =>
    count == 1 ? l10n.oneMemo : l10n.memoCount(count);

/// Returns a grammatically correct to-do task count label for [count].
String todoCountText(AppLocalizations l10n, int count) =>
    count == 1 ? l10n.oneTodo : l10n.todoCount(count);
