import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/wiki_link_helper.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';

Widget _wrapApp(Widget child) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  );
}

void main() {
  group('Sprint 14 [[Wiki-Link]] Autocomplete', () {
    test('detectActiveWikiLinkQuery ignores code blocks and completes [[Title]] cleanly', () {
      // Active unclosed [[query.
      final q = detectActiveWikiLinkQuery('Compare with [[Lin', 18);
      expect(q, isNotNull);
      expect(q!.start, 13);
      expect(q.query, 'Lin');

      final completed = applyWikiLinkCompletion(
        const TextEditingValue(
          text: 'Compare with [[Lin',
          selection: TextSelection.collapsed(offset: 18),
        ),
        q,
        'Linear Algebra',
      );
      expect(completed.text, 'Compare with [[Linear Algebra]] ');
      expect(completed.selection.baseOffset, completed.text.length);

      // Already closed [[Link]] or alias [[Target|alias returns null.
      expect(detectActiveWikiLinkQuery('See [[Done]] here', 17), isNull);
      expect(detectActiveWikiLinkQuery('See [[Target|al', 15), isNull);

      // Inside inline code or fenced code block returns null.
      expect(detectActiveWikiLinkQuery('Use `[[Code` here', 11), isNull);
      expect(detectActiveWikiLinkQuery('```\n[[InFence\n', 13), isNull);
    });

    testWidgets('WikiLinkSuggestionBar suggests matching notes and inserts on tap', (tester) async {
      final ctrl = TextEditingController(text: 'Ref [[Cal');
      ctrl.selection = const TextSelection.collapsed(offset: 9);
      addTearDown(ctrl.dispose);

      final docs = [
        DocumentSummary(
          id: 'd1',
          title: 'Calculus II',
          kind: DocumentKind.paged,
          createdAt: 0,
          updatedAt: 0,
          pageCount: 1,
          favorite: false,
          folderId: null,
          deletedAt: null,
          author: '',
          bookFormat: null,
          lastOpened: null,
        ),
        DocumentSummary(
          id: 'd2',
          title: 'History Notes',
          kind: DocumentKind.paged,
          createdAt: 0,
          updatedAt: 0,
          pageCount: 1,
          favorite: false,
          folderId: null,
          deletedAt: null,
          author: '',
          bookFormat: null,
          lastOpened: null,
        ),
      ];

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: WikiLinkSuggestionBar(controller: ctrl, documents: docs),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('wikilink-suggestion-bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('wikilink-opt-d1')), findsOneWidget);
      expect(find.byKey(const ValueKey('wikilink-opt-d2')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('wikilink-opt-d1')));
      await tester.pump();
      expect(ctrl.text, 'Ref [[Calculus II]] ');
    });
  });
}
