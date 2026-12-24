import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/errors.dart';
import 'package:meowo/l10n/count_text.dart';
import 'package:meowo/l10n/error_text.dart';
import 'package:meowo/l10n/l10n.dart';
import 'package:meowo/ui/text_limits.dart';

void main() {
  const enLocale = Locale('en');
  const zhLocale = Locale('zh');

  test('error mapping covers new platform/core codes and preserves unknown detail', () {
    final en = lookupAppLocalizations(enLocale);
    final zh = lookupAppLocalizations(zhLocale);
    expect(errorCodeText(en, 'file_pick_failed'), en.errorFilePickFailed);
    expect(errorCodeText(en, 'saf_busy'), en.errorSafBusy);
    expect(errorCodeText(en, 'export_create_failed'), en.errorExportCreateFailed);
    expect(errorCodeText(en, 'export_copy_failed'), en.errorExportCopyFailed);
    expect(errorCodeText(en, 'export_copy_cancelled'), en.errorExportCopyCancelled);
    expect(errorCodeText(en, 'pdf_export_failed'), en.errorPdfExportFailed);
    expect(errorCodeText(en, 'page_load_failed'), en.errorPageLoadFailed);
    expect(errorCodeText(en, 'file_not_found'), en.errorFileNotFound);
    expect(errorCodeText(en, 'folder_not_found'), en.errorFolderNotFound);
    expect(errorCodeText(en, 'workspace_open_failed'), en.errorWorkspaceUnavailable);
    expect(errorCodeText(en, 'no_pages'), en.exportRangeNoExportPages);
    expect(errorCodeText(zh, 'file_pick_failed'), zh.errorFilePickFailed);
    expect(errorCodeText(en, 'some_unknown_code'), en.errorGeneric);
    expect(errorCodeText(en, 'clipboard_failed'), en.copyFailed);
    expect(errorCodeText(en, 'url_open_failed'), en.openExternalLinkFailed);
    expect(errorCodeText(en, 'invalid_url'), en.openExternalLinkFailed);
    expect(errorCodeText(zh, 'clipboard_failed'), zh.copyFailed);
    expect(errorCodeText(zh, 'invalid_url'), zh.openExternalLinkFailed);

    expect(
      describeError(en, MeowoException('attachment_open_failed', 'no_handler')),
      en.attachmentOpenUnsupported,
    );
    expect(
      describeError(en, MeowoException('attachment_open_failed', 'viewer crashed')),
      en.openAttachmentFailed('viewer crashed'),
    );
    expect(
      describeError(en, MeowoException('some_new_code', 'Detailed failure')),
      'Detailed failure',
    );
    expect(
      describeError(en, StateError('boom')),
      en.operationFailed('Bad state: boom'),
    );
  });

  test('PDF warning translation handles Chinese and English core strings', () {
    final en = lookupAppLocalizations(enLocale);
    final zh = lookupAppLocalizations(zhLocale);
    expect(
      localizedPdfWarning(en, 'Page 3 has no raster overlay image'),
      en.exportWarningMissingOverlay(3),
    );
    expect(
      localizedPdfWarning(en, '第 3 页文字/图片叠加层无法嵌入: decode error'),
      en.exportWarningOverlayEmbedFailed(3, 'decode error'),
    );
    expect(
      localizedPdfWarning(zh, '第 4 页 PNG 回退位图无法嵌入: write failed'),
      zh.exportWarningBitmapEmbedFailed(4, 'write failed'),
    );
    expect(
      localizedPdfWarning(en, '第 5 页缺少 PNG 回退位图'),
      en.exportWarningMissingBitmap(5),
    );
    expect(localizedPdfWarning(en, 'already localized warning'), 'already localized warning');
  });

  test('count labels use singular and plural forms', () {
    final en = lookupAppLocalizations(enLocale);
    final zh = lookupAppLocalizations(zhLocale);
    expect(docCountText(en, 1), '1 document');
    expect(docCountText(en, 2), en.docCount(2));
    expect(docCountText(en, 2), contains('2'));
    expect(pageCountText(en, 1), '1 page');
    expect(pageCountText(en, 2), en.pageCount(2));
    expect(docCountText(zh, 1), zh.oneDocument);
    expect(pageCountText(zh, 1), zh.onePage);
  });

  test('truncateUtf8 and format edit never split code points', () {
    expect(truncateUtf8('hello', 10), 'hello');
    expect(truncateUtf8('abcdef', 3), 'abc');
    expect(truncateUtf8('汉汉汉', 7), '汉汉');
    expect(truncateUtf8('😀😀', 5), '😀');
    expect(truncateUtf8('abc', 0), '');

    const formatter = Utf8ByteLimitTextInputFormatter(7);
    final out = formatter.formatEditUpdate(
      TextEditingValue.empty,
      const TextEditingValue(
        text: '汉汉汉',
        selection: TextSelection.collapsed(offset: 3),
      ),
    );
    expect(out.text, '汉汉');
    expect(utf8.encode(out.text).length, lessThanOrEqualTo(7));
    expect(out.selection.baseOffset, 2);

    final ascii = formatter.formatEditUpdate(
      TextEditingValue.empty,
      const TextEditingValue(text: 'abcdef', selection: TextSelection.collapsed(offset: 6)),
    );
    expect(ascii.text, 'abcdef');
  });

  test('ARB files keep matching keys and placeholder names', () {
    final en = jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync()) as Map<String, dynamic>;
    final zh = jsonDecode(File('lib/l10n/app_zh.arb').readAsStringSync()) as Map<String, dynamic>;
    final enKeys = en.keys.where((k) => !k.startsWith('@')).toSet();
    final zhKeys = zh.keys.where((k) => !k.startsWith('@')).toSet();
    expect(zhKeys.difference(enKeys), isEmpty);
    expect(enKeys.difference(zhKeys), isEmpty);
    final placeholder = RegExp(r'\{([A-Za-z0-9_]+)\}');
    for (final key in enKeys) {
      final enText = en[key] as String;
      final zhText = zh[key] as String;
      final enPlaceholders =
          placeholder.allMatches(enText).map((m) => m.group(1)!).toSet();
      final zhPlaceholders =
          placeholder.allMatches(zhText).map((m) => m.group(1)!).toSet();
      expect(enPlaceholders, zhPlaceholders, reason: 'placeholder mismatch for $key');
    }
    for (final key in [
      'errorFilePickFailed',
      'errorSafBusy',
      'errorExportCreateFailed',
      'errorExportCopyFailed',
      'errorExportCopyCancelled',
      'errorPdfExportFailed',
      'layerHide',
      'layerShow',
      'layerLock',
      'layerUnlock',
      'oneDocument',
      'onePage',
      'titleRequired',
      'folderNameRequired',
      'colorBlack',
      'colorPeach',
      'exportWarningMissingOverlay',
      'canvasLabel',
    ]) {
      expect(enKeys, contains(key));
    }
  });
}
