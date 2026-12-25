import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/l10n/error_text.dart';
import 'package:meowo/l10n/l10n.dart';

void main() {
  test('English and Chinese ARB files share the same non-empty keys', () {
    final en = jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync()) as Map<String, dynamic>;
    final zh = jsonDecode(File('lib/l10n/app_zh.arb').readAsStringSync()) as Map<String, dynamic>;
    final enKeys = en.keys.where((k) => !k.startsWith('@') && k != '@@locale').toSet();
    final zhKeys = zh.keys.where((k) => !k.startsWith('@') && k != '@@locale').toSet();
    expect(zhKeys.difference(enKeys), isEmpty, reason: 'Chinese keys missing in English template');
    expect(enKeys.difference(zhKeys), isEmpty, reason: 'English keys missing in Chinese translation');
    for (final key in enKeys) {
      expect((en[key] as String).trim(), isNotEmpty, reason: 'empty en[$key]');
      expect((zh[key] as String).trim(), isNotEmpty, reason: 'empty zh[$key]');
    }
    final placeholder = RegExp(r'\{([A-Za-z0-9_]+)[,}]');
    for (final key in enKeys) {
      final enPlaceholders = placeholder
          .allMatches(en[key] as String)
          .map((m) => m.group(1)!)
          .toSet();
      final zhPlaceholders = placeholder
          .allMatches(zh[key] as String)
          .map((m) => m.group(1)!)
          .toSet();
      expect(
        zhPlaceholders,
        enPlaceholders,
        reason: 'placeholder mismatch for $key',
      );
    }
    for (final key in [
      'readerLayoutScroll',
      'readerLayoutPaged',
      'fitTextBox',
      'searchMatchContext',
      'exportAnnotatedPages',
      'exportNotePages',
      'exportBookmarkedPages',
      'copyBookmarksMarkdown',
    ]) {
      expect(en[key], isA<String>(), reason: key);
      expect(zh[key], isA<String>(), reason: key);
    }
    expect(en['readerLayoutScroll'], 'Continuous scroll');
    expect(en['readerLayoutPaged'], 'Paged view');
    expect(zh['readerLayoutScroll'], '连续滚动');
    expect(zh['readerLayoutPaged'], '分页阅读');
    expect(en['fitTextBox'], 'Fit text box');
    expect(zh['fitTextBox'], '适应文本框');
    expect(en['searchMatchContext'], 'Match context: {snippet}');
    expect(en['exportAnnotatedPages'], 'Annotated pages ({n})');
    expect(en['exportNotePages'], 'Note pages ({n})');
    expect(en['exportBookmarkedPages'], 'Bookmarked pages ({n})');
    expect(en['copyBookmarksMarkdown'], 'Copy as Markdown');
    expect(zh['copyBookmarksMarkdown'], '复制为 Markdown');
    expect(zh['searchMatchContext'], '匹配上下文：{snippet}');
    expect(zh['exportAnnotatedPages'], '有标注的页面（{n}）');
    expect(zh['exportNotePages'], '笔记页（{n}）');
    expect(zh['exportBookmarkedPages'], '已加书签的页面（{n}）');
  });

  test('reader page label tokens use Object placeholders without new keys', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final zh = lookupAppLocalizations(const Locale('zh'));
    expect(en.readingProgressFormat('iv', 12), 'Page iv of 12');
    expect(zh.readingProgressFormat('iv', 12), '第 iv / 12 页');
    expect(en.pageIndicator('Cover', 4), 'Page Cover of 4');
    expect(zh.pageIndicator('Cover', 4), '第 Cover / 4 页');
    expect(en.readingProgressFormat(3, 12), 'Page 3 of 12');
    expect(zh.readingProgressFormat(3, 12), '第 3 / 12 页');
  });

  test('errorCodeText maps clipboard_unsupported, invalid_path, and storage_migration_failed', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final zh = lookupAppLocalizations(const Locale('zh'));
    for (final code in [
      'clipboard_unsupported',
      'invalid_path',
      'storage_migration_failed',
    ]) {
      expect(errorCodeText(en, code), isNot(en.errorGeneric), reason: 'en[$code]');
      expect(errorCodeText(zh, code), isNot(zh.errorGeneric), reason: 'zh[$code]');
    }
    expect(errorCodeText(en, 'clipboard_unsupported'), en.copyFailed);
    expect(errorCodeText(zh, 'clipboard_unsupported'), zh.copyFailed);
  });
}
