import '../core/errors.dart';
import 'l10n.dart';

String? _mappedErrorCode(AppLocalizations l10n, String code) {
  return switch (code) {
    'workspace_read_only' => l10n.errorWorkspaceReadOnly,
    'save_failed' => l10n.saveFailedBody,
    'attachment_open_unsupported' => l10n.attachmentOpenUnsupported,
    'book_password_required' => l10n.errorBookPasswordRequired,
    'book_password_invalid' => l10n.errorBookPasswordInvalid,
    'asset_too_large' => l10n.errorAssetTooLarge,
    'asset_in_use' => l10n.errorAssetInUse,
    'asset_protected' => l10n.errorAssetProtected,
    'target_exists' => l10n.errorTargetExists,
    'workspace_format_unsupported' => l10n.errorWorkspaceFormatUnsupported,
    'book_open_failed' || 'book_import_failed' || 'not_a_book' => l10n.errorBookOpenFailed,
    'vector_unavailable' => l10n.errorVectorUnavailable,
    'source_open_failed' => l10n.errorSourceOpenFailed,
    'source_unavailable' => l10n.errorSourceUnavailable,
    'bookmark_limit_reached' => l10n.errorBookmarkLimitReached,
    'invalid_bookmark_label' => l10n.errorInvalidBookmarkLabel,
    'bookmark_not_found' => l10n.errorBookmarkNotFound,
    'text_layer_too_large' => l10n.errorTextLayerTooLarge,
    'page_reader_failed' || 'book_search_failed' => l10n.errorPageReaderFailed,
    'outline_load_failed' => l10n.errorOutlineLoadFailed,
    'document_not_found' || 'page_not_found' || 'invalid_document_format' ||
    'todo_not_found' || 'todo_item_not_found' || 'todo_list_not_found' ||
    'memo_not_found' =>
      l10n.errorDocumentNotFound,
    'legacy_document_format' || 'unsupported_document_version' => l10n.errorLegacyDocument,
    'out_of_memory' => l10n.errorOutOfMemory,
    'page_limit' => l10n.pageLimit,
    'book_source_immutable' => l10n.bookSourceImmutable,
    'layer_limit' => l10n.layerLimit,
    'layer_locked' => l10n.errorLayerLocked,
    'folder_depth_limit' => l10n.folderDepthLimit,
    'import_failed' || 'file_too_large' || 'file_unreadable' || 'unsupported_format' =>
      l10n.errorImportFailed,
    'file_not_found' || 'source_not_found' => l10n.errorFileNotFound,
    'file_pick_failed' => l10n.errorFilePickFailed,
    'saf_busy' => l10n.errorSafBusy,
    'export_create_failed' => l10n.errorExportCreateFailed,
    'export_copy_failed' => l10n.errorExportCopyFailed,
    'export_copy_cancelled' => l10n.errorExportCopyCancelled,
    'bad_request' || 'invalid_order' || 'invalid_structure' || 'invalid_path' ||
    'unknown_op' || 'invalid_handle' || 'bad_core' => l10n.errorInvalidRequest,
    'storage_failed' || 'storage_io_failed' || 'storage_open_failed' || 'storage_export_failed' ||
    'storage_migration_failed' || 'file_write_failed' || 'asset_write_failed' ||
    'asset_read_failed' || 'asset_corrupt' || 'asset_invalid' || 'core_call_failed' => l10n.errorStorage,
    'folder_not_found' => l10n.errorFolderNotFound,
    'target_directory_missing' => l10n.errorTargetDirectoryMissing,
    'workspace_open_failed' || 'workspace_unavailable' || 'workspace_archive_failed' =>
      l10n.errorWorkspaceUnavailable,
    'asset_not_found' || 'blob_not_downloaded' => l10n.errorAssetNotFound,
    'import_in_progress' => l10n.errorImportInProgress,
    'pdf_export_failed' || 'export_pdf_failed' => l10n.errorPdfExportFailed,
    'invalid_backup' => l10n.vaultBackupInvalid,
    'no_pages' => l10n.exportRangeNoExportPages,
    'image_unavailable' => l10n.imageUnavailable,
    'page_load_failed' || 'render_failed' => l10n.errorPageLoadFailed,
    'clipboard_failed' || 'clipboard_unsupported' => l10n.copyFailed,
    'url_open_failed' || 'invalid_url' || 'url_open_unsupported' =>
      l10n.openExternalLinkFailed,
    _ => null,
  };
}

/// Maps stable core error codes to localized, actionable messages.
String errorCodeText(AppLocalizations l10n, String code) {
  if (code == 'attachment_open_failed') {
    return l10n.openAttachmentFailed(l10n.errorGeneric);
  }
  return _mappedErrorCode(l10n, code) ?? l10n.errorGeneric;
}

/// Localizes any thrown error. Known error codes are mapped to localized
/// messages; unknown [MeowoException] values fall back to their message so
/// diagnostics are not silently replaced with a generic error.
String describeError(AppLocalizations l10n, Object error) {
  if (error is MeowoException) {
    if (error.code == 'attachment_open_failed') {
      final detail = error.message.trim();
      if (detail == 'no_handler' || detail.contains('no_handler')) {
        return l10n.attachmentOpenUnsupported;
      }
      return l10n.openAttachmentFailed(detail.isEmpty ? l10n.errorGeneric : detail);
    }
    final mapped = _mappedErrorCode(l10n, error.code);
    if (mapped != null) return mapped;
    final detail = error.message.trim();
    return detail.isEmpty ? l10n.errorGeneric : detail;
  }
  return l10n.operationFailed(error.toString());
}

String fallbackReasonText(AppLocalizations l10n, String reason) {
  return switch (reason) {
    'missing_book_source' || 'source_unavailable' => l10n.fallbackMissingSource,
    'source_open_failed' => l10n.errorSourceOpenFailed,
    'epub_fixed_page' => l10n.fallbackEpub,
    'encrypted_pdf' || 'encrypted_pdf_no_password' => l10n.fallbackEncrypted,
    'source_not_pdf' => l10n.fallbackNotPdf,
    'source_page_out_of_range' => l10n.fallbackPageOutOfRange,
    'missing_source_index' => l10n.fallbackMissingIndex,
    'large_source_raster' => l10n.fallbackLargeSource,
    'source_stream_failed' => l10n.fallbackStreamFailed,
    'vector_render_failed' => l10n.fallbackVectorFailed,
    'missing_page_bitmap' => l10n.fallbackMissingBitmap,
    _ => l10n.fallbackUnknown,
  };
}

/// Translates warning strings produced by older native export workers into the
/// current locale until the native layer emits stable warning codes.
String localizedPdfWarning(AppLocalizations l10n, String warning) {
  final text = warning.trim();
  final missingOverlayEn =
      RegExp(r'^Page (\d+) has no raster overlay image$').firstMatch(text);
  if (missingOverlayEn != null) {
    return l10n.exportWarningMissingOverlay(int.parse(missingOverlayEn.group(1)!));
  }
  final overlayZh =
      RegExp(r'^第 (\d+) 页文字/图片叠加层无法嵌入[:：]\s*(.*)$').firstMatch(text);
  if (overlayZh != null) {
    return l10n.exportWarningOverlayEmbedFailed(
      int.parse(overlayZh.group(1)!),
      overlayZh.group(2)!.trim(),
    );
  }
  final bitmapZh =
      RegExp(r'^第 (\d+) 页 PNG 回退位图无法嵌入[:：]\s*(.*)$').firstMatch(text);
  if (bitmapZh != null) {
    return l10n.exportWarningBitmapEmbedFailed(
      int.parse(bitmapZh.group(1)!),
      bitmapZh.group(2)!.trim(),
    );
  }
  final missingBitmapZh = RegExp(r'^第 (\d+) 页缺少 PNG 回退位图$').firstMatch(text);
  if (missingBitmapZh != null) {
    return l10n.exportWarningMissingBitmap(int.parse(missingBitmapZh.group(1)!));
  }
  return warning;
}
