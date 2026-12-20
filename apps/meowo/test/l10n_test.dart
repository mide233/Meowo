import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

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
    for (final key in ['readerLayoutScroll', 'readerLayoutPaged', 'fitTextBox']) {
      expect(en[key], isA<String>(), reason: key);
      expect(zh[key], isA<String>(), reason: key);
    }
    expect(en['readerLayoutScroll'], 'Continuous scroll');
    expect(en['readerLayoutPaged'], 'Paged view');
    expect(zh['readerLayoutScroll'], '连续滚动');
    expect(zh['readerLayoutPaged'], '分页阅读');
    expect(en['fitTextBox'], 'Fit text box');
    expect(zh['fitTextBox'], '适应文本框');
  });
}
