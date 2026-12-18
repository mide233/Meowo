import '../core/errors.dart';
import 'l10n.dart';

/// Maps stable core error codes to localized, actionable messages.
String errorCodeText(AppLocalizations l10n, String code) {
  return switch (code) {
    'workspace_read_only' => l10n.errorWorkspaceReadOnly,
    'save_failed' => l10n.saveFailedBody,
    'attachment_open_unsupported' => l10n.attachmentOpenUnsupported,
    'attachment_open_failed' => l10n.openAttachmentFailed(l10n.errorGeneric),
    'book_password_required' => l10n.errorBookPasswordRequired,
    'book_password_invalid' => l10n.errorBookPasswordInvalid,
    'asset_too_large' => l10n.errorAssetTooLarge,
    'asset_in_use' => l10n.errorAssetInUse,
    'asset_protected' => l10n.errorAssetProtected,
    'target_exists' => l10n.errorTargetExists,
    'workspace_format_unsupported' => l10n.errorWorkspaceFormatUnsupported,
    'book_open_failed' || 'book_import_failed' => l10n.errorBookOpenFailed,
    'vector_unavailable' => l10n.errorVectorUnavailable,
    'document_not_found' || 'page_not_found' => l10n.errorDocumentNotFound,
    'legacy_document_format' || 'unsupported_document_version' => l10n.errorLegacyDocument,
    'out_of_memory' => l10n.errorOutOfMemory,
    'page_limit' => l10n.pageLimit,
    'book_source_immutable' => l10n.bookSourceImmutable,
    'layer_limit' => l10n.layerLimit,
    'folder_depth_limit' => l10n.folderDepthLimit,
    'import_failed' || 'file_too_large' || 'file_unreadable' => l10n.errorImportFailed,
    _ => l10n.errorGeneric,
  };
}

/// Localizes any thrown error; unknown errors fall back to their raw text in
/// the operation-specific UI message.
String describeError(AppLocalizations l10n, Object error) {
  if (error is MeowoException) return errorCodeText(l10n, error.code);
  return error.toString();
}

String fallbackReasonText(AppLocalizations l10n, String reason) {
  return switch (reason) {
    'missing_book_source' || 'source_unavailable' => l10n.fallbackMissingSource,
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
