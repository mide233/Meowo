// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Meowo';

  @override
  String get appTagline => 'Local-first handwriting & reading';

  @override
  String get library => 'Library';

  @override
  String get settings => 'Settings';

  @override
  String get cancel => 'Cancel';

  @override
  String get confirm => 'Confirm';

  @override
  String get save => 'Save';

  @override
  String get done => 'Done';

  @override
  String get close => 'Close';

  @override
  String get delete => 'Delete';

  @override
  String get more => 'More';

  @override
  String get rename => 'Rename';

  @override
  String get create => 'Create';

  @override
  String get move => 'Move';

  @override
  String get open => 'Open';

  @override
  String get export => 'Export';

  @override
  String get retry => 'Retry';

  @override
  String get reset => 'Reset';

  @override
  String get apply => 'Apply';

  @override
  String get back => 'Back';

  @override
  String get untitled => 'Untitled';

  @override
  String get allDocuments => 'All';

  @override
  String get favorites => 'Favorites';

  @override
  String get trash => 'Trash';

  @override
  String get allFolders => 'All folders';

  @override
  String get folders => 'Folders';

  @override
  String get newFolder => 'New folder';

  @override
  String get folderName => 'Folder name';

  @override
  String get renameFolder => 'Rename folder';

  @override
  String get deleteFolder => 'Delete folder';

  @override
  String get deleteFolderBody =>
      'Documents in this folder move to Unclassified; child folders move to the folder above.';

  @override
  String get folderDepthLimit => 'Folders can be nested up to three levels.';

  @override
  String get noDocuments => 'Nothing here yet';

  @override
  String get noDocumentsBody =>
      'Create a note or import a PDF, EPUB, or Markdown file to get started.';

  @override
  String get noSearchResults => 'No matching documents';

  @override
  String get noSearchResultsBody => 'Try a different title or keyword.';

  @override
  String get noTrash => 'Trash is empty';

  @override
  String get noTrashBody => 'Deleted documents appear here.';

  @override
  String get newDocument => 'Add';

  @override
  String get newPaged => 'Paged note';

  @override
  String get newInfinite => 'Infinite canvas';

  @override
  String get importPdf => 'Import PDF';

  @override
  String get importEpub => 'Import EPUB';

  @override
  String get importMarkdown => 'Import Markdown';

  @override
  String get importMeowo => 'Import .meowo package';

  @override
  String get searchHint => 'Search documents';

  @override
  String get sortBy => 'Sort';

  @override
  String get sortUpdated => 'Recently updated';

  @override
  String get sortCreated => 'Recently created';

  @override
  String get sortTitle => 'Title A–Z';

  @override
  String get select => 'Select';

  @override
  String get selectAll => 'Select all';

  @override
  String get clearSelection => 'Clear';

  @override
  String selectedCount(Object n) {
    return '$n selected';
  }

  @override
  String docCount(Object n) {
    return '$n documents';
  }

  @override
  String get moveToFolder => 'Move to folder';

  @override
  String get unclassified => 'Unclassified';

  @override
  String get moveHere => 'Move here';

  @override
  String get moveToTrash => 'Move to trash';

  @override
  String moveToTrashBody(Object n) {
    return '$n document(s) will be moved to Trash.';
  }

  @override
  String get restore => 'Restore';

  @override
  String get deleteForever => 'Delete permanently';

  @override
  String get deleteForeverBody => 'This cannot be undone.';

  @override
  String get emptyTrash => 'Empty trash';

  @override
  String emptyTrashBody(Object n) {
    return 'Permanently delete $n document(s)?';
  }

  @override
  String get favorite => 'Favorite';

  @override
  String get unfavorite => 'Remove favorite';

  @override
  String get exportSnapshot => 'Export .meowo copy';

  @override
  String get kindPaged => 'Note';

  @override
  String get kindInfinite => 'Canvas';

  @override
  String get kindBook => 'Book';

  @override
  String get viewGrid => 'Grid view';

  @override
  String get viewList => 'List view';

  @override
  String get epubTypography => 'Reading settings';

  @override
  String pageCount(Object n) {
    return '$n pages';
  }

  @override
  String importingTitle(Object label) {
    return 'Importing $label…';
  }

  @override
  String get importPhaseReading => 'Reading file';

  @override
  String get importPhaseRendering => 'Rendering pages';

  @override
  String get importPhaseSaving => 'Saving pages';

  @override
  String get importPhaseDone => 'Done';

  @override
  String get importKeepOpen =>
      'Import runs in the background. Keep the app open.';

  @override
  String importPagesProgress(Object completed, Object total) {
    return '$completed / $total';
  }

  @override
  String get importManyPagesTitle => 'Large book';

  @override
  String importManyPagesBody(Object pageCount) {
    return 'This book has $pageCount pages. Importing may take a while and use disk space.';
  }

  @override
  String get importContinue => 'Continue';

  @override
  String get passwordTitle => 'Password required';

  @override
  String get passwordHint => 'Enter the PDF password';

  @override
  String get passwordInvalid => 'Incorrect password. Try again.';

  @override
  String get paperPreset => 'Paper';

  @override
  String get paperLandscape => 'Landscape';

  @override
  String get paperBackground => 'Background';

  @override
  String get bgBlank => 'Blank';

  @override
  String get bgRuled => 'Ruled';

  @override
  String get bgGrid => 'Grid';

  @override
  String get bgDotted => 'Dotted';

  @override
  String get titleLabel => 'Title';

  @override
  String get newPagedTitle => 'New paged note';

  @override
  String get newInfiniteTitle => 'New infinite canvas';

  @override
  String get documentTitleDefaultPaged => 'Untitled note';

  @override
  String get documentTitleDefaultInfinite => 'Untitled canvas';

  @override
  String get renameDocument => 'Rename document';

  @override
  String get settingsLanguage => 'Language';

  @override
  String get languageSystem => 'System';

  @override
  String get languageChinese => '简体中文';

  @override
  String get languageEnglish => 'English';

  @override
  String get settingsTheme => 'Theme';

  @override
  String get themeSystem => 'System';

  @override
  String get themeLight => 'Light';

  @override
  String get themeDark => 'Dark';

  @override
  String get settingsStorage => 'Library location';

  @override
  String get settingsVersion => 'Version';

  @override
  String get readOnlyBanner => 'Opened read-only in another window';

  @override
  String legacyBackupNotice(Object path) {
    return 'A legacy library was archived to $path and a fresh library was created.';
  }

  @override
  String get backToLibrary => 'Library';

  @override
  String get saveSaved => 'Saved';

  @override
  String get saveSaving => 'Saving…';

  @override
  String get saveFailed => 'Save failed';

  @override
  String get saveFailedBody =>
      'Changes are kept in memory. Retry saving before closing.';

  @override
  String get undo => 'Undo';

  @override
  String get redo => 'Redo';

  @override
  String get exportMeowo => 'Export .meowo copy';

  @override
  String get exportPng => 'Export current page as PNG';

  @override
  String get exportPdf => 'Export PDF';

  @override
  String get attachments => 'Attachments';

  @override
  String get pressureCurve => 'Pressure curve';

  @override
  String get layers => 'Layers';

  @override
  String get toolPen => 'Pen';

  @override
  String get toolHighlighter => 'Highlighter';

  @override
  String get toolEraser => 'Eraser';

  @override
  String get toolSelect => 'Select';

  @override
  String get toolHand => 'Hand';

  @override
  String get penColor => 'Ink color';

  @override
  String get strokeWidth => 'Stroke width';

  @override
  String get brushPresets => 'Brush presets';

  @override
  String get brushPresetFine => 'Fine';

  @override
  String get brushPresetStandard => 'Standard';

  @override
  String get brushPresetBold => 'Bold';

  @override
  String get brushPresetHighlighter => 'Highlighter';

  @override
  String get recentColors => 'Recent colors';

  @override
  String get eraserPixel => 'Pixel eraser';

  @override
  String get eraserStroke => 'Whole stroke';

  @override
  String get eraserScopeLayer => 'Current layer';

  @override
  String get eraserScopeAll => 'Visible layers';

  @override
  String get insertMenu => 'Insert';

  @override
  String get insertText => 'Text box';

  @override
  String get insertImage => 'Image';

  @override
  String get insertAttachment => 'Attachment';

  @override
  String get insertBody => 'Page text';

  @override
  String get bodyOnlyPaged => 'Page text is available on paged notes.';

  @override
  String get selectRect => 'Rectangle select';

  @override
  String get selectLasso => 'Freeform select';

  @override
  String get edit => 'Edit';

  @override
  String get copy => 'Copy';

  @override
  String get paste => 'Paste';

  @override
  String get attachmentOpen => 'Open with system app';

  @override
  String get attachmentOpenUnsupported =>
      'Opening attachments in another app is not supported on this platform yet.';

  @override
  String get attachmentsEmpty => 'No attachments';

  @override
  String get attachmentsEmptyBody =>
      'Add any file to keep it inside this document.';

  @override
  String get attachmentAdd => 'Add attachment';

  @override
  String get attachmentReferenced => 'In use';

  @override
  String get attachmentUnreferenced => 'Unused';

  @override
  String attachmentRefPage(Object page) {
    return 'Page $page';
  }

  @override
  String get attachmentDeleteBlocked =>
      'This attachment is still used on the canvas or in text.';

  @override
  String layerDefault(Object n) {
    return 'Layer $n';
  }

  @override
  String get layerAdd => 'Add layer';

  @override
  String get layerDelete => 'Delete layer';

  @override
  String get layerRename => 'Rename layer';

  @override
  String get layerNameHint => 'Layer name';

  @override
  String get layerMoveUp => 'Move layer up';

  @override
  String get layerMoveDown => 'Move layer down';

  @override
  String get layerOpacity => 'Opacity';

  @override
  String get layerLocked => 'Locked';

  @override
  String get layerHidden => 'Hidden';

  @override
  String get layerLimit => 'A page can have at most 5 layers.';

  @override
  String get layerMinimum => 'A page needs at least one layer.';

  @override
  String get activeLayerLocked => 'The active layer is locked.';

  @override
  String get activeLayerHidden => 'The active layer is hidden.';

  @override
  String pageIndicator(Object current, Object total) {
    return 'Page $current of $total';
  }

  @override
  String get previousPage => 'Previous page';

  @override
  String get nextPage => 'Next page';

  @override
  String get pageOverview => 'Pages';

  @override
  String get addPage => 'Insert page';

  @override
  String get duplicatePage => 'Duplicate page';

  @override
  String get deletePage => 'Delete page';

  @override
  String get deletePageBody => 'Delete this page and its contents?';

  @override
  String get pageMinimum => 'A document needs at least one page.';

  @override
  String get pageLimit => 'A paged document can have at most 500 pages.';

  @override
  String get bookSourceImmutable =>
      'Source pages are read-only for structure: you can annotate on them, but cannot edit, delete, or reorder source pages.';

  @override
  String get notePageLabel => 'Note';

  @override
  String get sourcePageLabel => 'Source';

  @override
  String get bookSourceHint =>
      'Source page content and structure are read-only. You can annotate directly on source pages (ink, highlights, elements); insert note pages to edit page text.';

  @override
  String get infiniteCanvasLabel => 'Infinite canvas';

  @override
  String get resetOrigin => 'Reset to origin';

  @override
  String get fitContent => 'Fit content';

  @override
  String get fitTextBox => 'Fit text box';

  @override
  String get fitPage => 'Fit page';

  @override
  String get zoom => 'Zoom';

  @override
  String get emptyCanvasNotice => 'Nothing to fit yet';

  @override
  String get textEditorAddTitle => 'Insert text box';

  @override
  String get textEditorEditTitle => 'Edit text';

  @override
  String get bodyEditorAddTitle => 'Add page text';

  @override
  String get bodyEditorEditTitle => 'Edit page text';

  @override
  String get markdownSource => 'Markdown';

  @override
  String get markdownPreview => 'Preview';

  @override
  String get markdownHint => 'Write Markdown…';

  @override
  String get bodyNoBookSource => 'Source pages cannot contain page text.';

  @override
  String get imageEditTitle => 'Edit image';

  @override
  String get cropLeft => 'Left';

  @override
  String get cropRight => 'Right';

  @override
  String get cropTop => 'Top';

  @override
  String get cropBottom => 'Bottom';

  @override
  String get rotateLeft => 'Rotate left';

  @override
  String get rotateRight => 'Rotate right';

  @override
  String get flipHorizontal => 'Flip horizontally';

  @override
  String get flipVertical => 'Flip vertically';

  @override
  String get imageUnavailable => 'Image unavailable';

  @override
  String get imageLoadFailed => 'Unable to load image';

  @override
  String get pressureCurveTitlePen => 'Pen pressure curve';

  @override
  String get pressureCurveTitleHighlighter => 'Highlighter pressure curve';

  @override
  String get pressureCurveBody =>
      'Drag control points to shape how pressure affects stroke width.';

  @override
  String get exportPdfTitle => 'Export PDF';

  @override
  String get exportPdfRangeBody =>
      'Choose which pages to export. Page numbers follow the current document order.';

  @override
  String exportAllPages(Object n) {
    return 'All pages ($n)';
  }

  @override
  String exportCurrentPage(Object n) {
    return 'Current page ($n)';
  }

  @override
  String get exportCustomRange => 'Custom range';

  @override
  String get exportRangeHint => 'e.g. 1-3, 5, 8-9';

  @override
  String get exportRangeEmpty => 'Enter a page range.';

  @override
  String exportRangeToken(Object token) {
    return 'Unrecognized page range: $token';
  }

  @override
  String exportRangeStartEnd(Object token) {
    return 'Range start is greater than end: $token';
  }

  @override
  String exportRangeOutOfBounds(Object page, Object total) {
    return 'Page $page is out of range (1–$total).';
  }

  @override
  String get exportRangeStartAtOne => 'Pages start at 1.';

  @override
  String get exportRangeEmptyItem => 'Page range contains an empty item.';

  @override
  String get exportRangeNoPages => 'No pages selected.';

  @override
  String get exportRangeNoExportPages =>
      'This document has no pages to export.';

  @override
  String get exportButton => 'Export';

  @override
  String get exportOverwriteTitle => 'File already exists';

  @override
  String exportOverwriteBody(Object path) {
    return 'A file already exists at:\n$path\n\nReplace it?';
  }

  @override
  String get replace => 'Replace';

  @override
  String get exportPdfProgressTitle => 'Exporting PDF';

  @override
  String get exportPdfPhasePreparing =>
      'Rendering text, images and attachment icons…';

  @override
  String get exportPdfPhaseExporting => 'Writing vector pages…';

  @override
  String get exportPdfPhaseSaving => 'Saving PDF…';

  @override
  String get exportPdfPhaseCancelling => 'Cancelling…';

  @override
  String get exportPdfPhaseDone => 'Finishing…';

  @override
  String get exportCancel => 'Cancel';

  @override
  String get exportCancelling => 'Cancelling…';

  @override
  String get exportCancelled => 'Export cancelled';

  @override
  String exportPagesProgress(Object completed, Object total) {
    return '$completed / $total pages';
  }

  @override
  String get exportPdfSuccessTitle => 'PDF exported';

  @override
  String get exportSavedAt => 'Saved to';

  @override
  String exportedPagesRange(Object ranges) {
    return 'Exported pages: $ranges';
  }

  @override
  String exportFallbackTitle(Object count) {
    return 'PNG fallback pages ($count)';
  }

  @override
  String exportFallbackPage(Object page, Object reason) {
    return 'Page $page · $reason';
  }

  @override
  String exportWarningsTitle(Object count) {
    return 'Warnings ($count)';
  }

  @override
  String get pdfExportEstimateTitle => 'Export may take a while';

  @override
  String pdfExportEstimateBody(Object size, Object time) {
    return 'Estimated size $size, estimated time $time.\n\nThis is only an estimate; you can continue.';
  }

  @override
  String get pdfExportContinue => 'Continue';

  @override
  String durationSeconds(Object seconds) {
    return '$seconds s';
  }

  @override
  String durationMinutes(Object minutes) {
    return '$minutes min';
  }

  @override
  String get fallbackMissingSource => 'Original PDF is unavailable';

  @override
  String get fallbackEpub => 'EPUB fixed pages use PNG snapshots';

  @override
  String get fallbackEncrypted => 'Encrypted PDF pages use PNG snapshots';

  @override
  String get fallbackNotPdf => 'Book source is not a PDF';

  @override
  String get fallbackPageOutOfRange => 'Source page index is out of range';

  @override
  String get fallbackMissingIndex => 'Source page index is missing';

  @override
  String get fallbackLargeSource =>
      'PDF is larger than 128 MiB and uses PNG pages';

  @override
  String get fallbackStreamFailed => 'Original PDF could not be read';

  @override
  String get fallbackVectorFailed => 'Vector rendering failed';

  @override
  String get fallbackMissingBitmap => 'PNG page snapshot is missing';

  @override
  String get fallbackUnknown => 'Unknown reason';

  @override
  String get exportPngInfinite => 'PNG exported (cropped to content)';

  @override
  String get exportPngPage => 'PNG exported';

  @override
  String exportMeowoSuccess(Object path) {
    return 'Exported to $path';
  }

  @override
  String exportFailed(Object error) {
    return 'Export failed: $error';
  }

  @override
  String exportPngFailed(Object error) {
    return 'PNG export failed: $error';
  }

  @override
  String exportPdfFailed(Object error) {
    return 'PDF export failed: $error';
  }

  @override
  String saveFailedMessage(Object error) {
    return 'Save failed: $error';
  }

  @override
  String openAttachmentFailed(Object error) {
    return 'Unable to open attachment: $error';
  }

  @override
  String importFailed(Object error) {
    return 'Import failed: $error';
  }

  @override
  String operationFailed(Object error) {
    return 'Something went wrong: $error';
  }

  @override
  String get copyDetails => 'Copy details';

  @override
  String get startupErrorTitle => 'Meowo could not start';

  @override
  String get startupErrorBody =>
      'The library could not be opened. Check the details below, then restart the app.';

  @override
  String get errorWorkspaceReadOnly =>
      'The library is open read-only in another window.';

  @override
  String get errorBookPasswordRequired =>
      'This book is password-protected. Enter its password to import.';

  @override
  String get errorBookPasswordInvalid => 'Incorrect password.';

  @override
  String get errorAssetTooLarge =>
      'This file is larger than the 512 MiB attachment limit.';

  @override
  String get errorAssetInUse => 'This asset is still referenced.';

  @override
  String get errorAssetProtected => 'Book internals cannot be deleted.';

  @override
  String get errorTargetExists => 'A file with that name already exists.';

  @override
  String get errorWorkspaceFormatUnsupported =>
      'This library uses an old or unsupported format.';

  @override
  String get errorBookOpenFailed => 'Unable to open this book.';

  @override
  String get errorImportFailed => 'Unable to import this file.';

  @override
  String get errorVectorUnavailable => 'Vector pages are not available.';

  @override
  String get errorDocumentNotFound => 'Document not found.';

  @override
  String get errorLegacyDocument => 'This document uses an old format.';

  @override
  String get errorOutOfMemory => 'The operation ran out of memory.';

  @override
  String get errorGeneric => 'Unexpected error.';

  @override
  String get libraryTab => 'Library';

  @override
  String get closeTab => 'Close tab';

  @override
  String get pagePickerTitle => 'Pages';

  @override
  String get addNotePage => 'Insert note page';

  @override
  String get addNotePageSubtitle =>
      'Adds an editable page after the current page.';

  @override
  String get readOnlySessionTitle => 'Read-only mode';

  @override
  String get readOnlySessionBody =>
      'Another Meowo window is using this library. You can browse and export, but editing is disabled.';

  @override
  String get pageTextOverflowHint => 'Text overflows this box';

  @override
  String get errorFileNotFound => 'File not found.';

  @override
  String get errorStorage => 'Storage operation failed.';

  @override
  String get errorInvalidRequest => 'The request is invalid.';

  @override
  String get errorPageLoadFailed => 'Unable to load this page.';

  @override
  String get errorFolderNotFound => 'Folder not found.';

  @override
  String get errorTargetDirectoryMissing =>
      'The destination folder does not exist.';

  @override
  String get errorWorkspaceUnavailable => 'The library is not available.';

  @override
  String get errorAssetNotFound => 'Attachment not found.';

  @override
  String get errorImportInProgress => 'Another import is already running.';

  @override
  String get errorPdfExportFailed => 'PDF export failed.';

  @override
  String get layerHide => 'Hide layer';

  @override
  String get layerShow => 'Show layer';

  @override
  String get layerLock => 'Lock layer';

  @override
  String get layerUnlock => 'Unlock layer';

  @override
  String get importFile => 'Import';

  @override
  String get colorBlack => 'Black';

  @override
  String get colorRed => 'Red';

  @override
  String get colorOrange => 'Orange';

  @override
  String get colorGreen => 'Green';

  @override
  String get colorBlue => 'Blue';

  @override
  String get colorPurple => 'Purple';

  @override
  String get colorYellow => 'Yellow';

  @override
  String get colorGray => 'Gray';

  @override
  String get colorCoral => 'Coral';

  @override
  String get colorCyan => 'Cyan';

  @override
  String get colorMint => 'Mint';

  @override
  String get colorLavender => 'Lavender';

  @override
  String get colorPeach => 'Peach';

  @override
  String get titleRequired => 'Title cannot be empty.';

  @override
  String get folderNameRequired => 'Enter a folder name.';

  @override
  String exportWarningMissingOverlay(Object page) {
    return 'Page $page has no rendered overlay image';
  }

  @override
  String exportWarningOverlayEmbedFailed(Object detail, Object page) {
    return 'Page $page: text/image overlay could not be embedded ($detail)';
  }

  @override
  String exportWarningBitmapEmbedFailed(Object detail, Object page) {
    return 'Page $page: PNG fallback image could not be embedded ($detail)';
  }

  @override
  String exportWarningMissingBitmap(Object page) {
    return 'Page $page is missing its PNG fallback image';
  }

  @override
  String get canvasLabel => 'Drawing canvas';

  @override
  String get oneDocument => '1 document';

  @override
  String get onePage => '1 page';

  @override
  String get errorFilePickFailed => 'Unable to pick a file.';

  @override
  String get errorSafBusy =>
      'Another save dialog is already open. Finish or cancel it first.';

  @override
  String get errorExportCreateFailed => 'Unable to create the export file.';

  @override
  String get errorExportCopyFailed =>
      'Unable to copy the exported file to the chosen location.';

  @override
  String get errorExportCopyCancelled => 'Export was cancelled while copying.';

  @override
  String get toolTextSelect => 'Text select';

  @override
  String get sortRecentlyOpened => 'Recently opened';

  @override
  String readingProgressFormat(Object page, Object total) {
    return 'Page $page of $total';
  }

  @override
  String get continueReading => 'Continue reading';

  @override
  String get errorSourceOpenFailed =>
      'Unable to open the original book source.';

  @override
  String get errorSourceUnavailable =>
      'The original book source is unavailable.';

  @override
  String get errorBookmarkLimitReached => 'You can add up to 40 bookmarks.';

  @override
  String get errorInvalidBookmarkLabel =>
      'Bookmark label must be at most 40 characters and 120 bytes.';

  @override
  String get errorBookmarkNotFound => 'Bookmark not found.';

  @override
  String get errorTextLayerTooLarge =>
      'This page\'s text layer is too large to display.';

  @override
  String get errorPageReaderFailed => 'Unable to read this page\'s text layer.';

  @override
  String get readerSearch => 'Search in book';

  @override
  String get readerOutline => 'Contents';

  @override
  String get readerBookmarkAdd => 'Add bookmark';

  @override
  String get readerBookmarkRemove => 'Remove bookmark';

  @override
  String get readerBookmarkAdded => 'Bookmark added';

  @override
  String get readerBookmarkRemoved => 'Bookmark removed';

  @override
  String get readerBookmarks => 'Bookmarks';

  @override
  String get readerPageText => 'Page text';

  @override
  String get readerAnnotate => 'Annotate';

  @override
  String get readerTools => 'Tools';

  @override
  String get readingMode => 'Reading mode';

  @override
  String get readerSelectText => 'Select text';

  @override
  String get readerHand => 'Swipe pages';

  @override
  String get readerLayoutScroll => 'Continuous scroll';

  @override
  String get readerLayoutPaged => 'Paged view';

  @override
  String get searchInBookTitle => 'Search in book';

  @override
  String get searchFieldHint => 'Search this book';

  @override
  String get searchPrompt => 'Enter a word or phrase to search this book.';

  @override
  String get searchLoading => 'Searching…';

  @override
  String get searchNoResults => 'No matches found';

  @override
  String get searchNoResultsBody => 'Try a different word or phrase.';

  @override
  String searchResultsCount(Object n) {
    return '$n matches';
  }

  @override
  String get searchTruncated => 'Showing the first 200 matches.';

  @override
  String get searchTextOnlyNotice =>
      'Matches use saved page text. Highlights are not available for this book.';

  @override
  String get searchUnavailable => 'Search is unavailable for this book';

  @override
  String get searchUnavailableBody =>
      'This book has no extractable text layer, or it uses image pages. OCR is not available.';

  @override
  String searchMatchPosition(Object current, Object total) {
    return '$current of $total';
  }

  @override
  String get previousMatch => 'Previous match';

  @override
  String get nextMatch => 'Next match';

  @override
  String get searchClear => 'Clear search';

  @override
  String get outlineEmpty => 'No contents available';

  @override
  String get outlineEmptyBody =>
      'This book does not include a table of contents.';

  @override
  String get readerUnavailableTitle => 'Reading tools unavailable';

  @override
  String get readerUnavailableBody =>
      'This book has no searchable text layer or outline. Image pages and protected books are not OCR-processed.';

  @override
  String get pageTextEmpty => 'No extracted text on this page';

  @override
  String get pageTextEmptyBody =>
      'The source may be an image or have no text layer. OCR is not available.';

  @override
  String get copyAll => 'Copy all';

  @override
  String get copyBookmarksMarkdown => 'Copy as Markdown';

  @override
  String get exportMarkdown => 'Export notes as Markdown';

  @override
  String get copied => 'Copied';

  @override
  String get copyFailed => 'Copy failed';

  @override
  String get externalLinkTitle => 'External link';

  @override
  String get externalLinkBody =>
      'This link points outside the book and will not open automatically. Copy the address if you want to open it yourself.';

  @override
  String get bookmarkLabelTitle => 'Bookmark label';

  @override
  String get bookmarkLabelHint => 'Optional label';

  @override
  String get bookmarksEmpty => 'No bookmarks';

  @override
  String get bookmarksEmptyBody =>
      'Bookmark pages to jump back to them quickly.';

  @override
  String get bookmarkEditLabel => 'Edit bookmark label';

  @override
  String get jumpToPage => 'Go to page';

  @override
  String jumpToPageHint(Object total) {
    return 'Page 1–$total';
  }

  @override
  String get go => 'Go';

  @override
  String pageJumpInvalid(Object total) {
    return 'Enter a page between 1 and $total.';
  }

  @override
  String get filterAllPages => 'All';

  @override
  String get filterNotePages => 'Notes';

  @override
  String get filterAnnotated => 'Annotated';

  @override
  String get filterBookmarked => 'Bookmarked';

  @override
  String get filterEmptyNotes => 'No note pages';

  @override
  String get filterEmptyAnnotated => 'No annotated pages';

  @override
  String get filterEmptyBookmarked => 'No bookmarked pages';

  @override
  String annotationsCount(Object n) {
    return '$n annotations';
  }

  @override
  String pageTileSemantic(int page, int total, String annotations) {
    return 'Page $page of $total, $annotations';
  }

  @override
  String get bookmarkMarker => 'Bookmarked';

  @override
  String get pageReorderFailed => 'Could not move this page.';

  @override
  String get pageActions => 'Page actions';

  @override
  String get insertNotePageBody =>
      'Choose where to add the editable note page.';

  @override
  String get insertAfterCurrent => 'After current page';

  @override
  String get insertAtEnd => 'At end of document';

  @override
  String get insertPageFailed => 'Could not insert the page.';

  @override
  String get moveToEnd => 'Move to end';

  @override
  String get readerMenu => 'Reading tools';

  @override
  String get oneSearchMatch => '1 match';

  @override
  String get oneAnnotation => '1 annotation';

  @override
  String get errorOutlineLoadFailed => 'Unable to load the book outline.';

  @override
  String get toolShape => 'Shape';

  @override
  String get shapeKind => 'Shape type';

  @override
  String get shapeLine => 'Line';

  @override
  String get shapeArrow => 'Arrow';

  @override
  String get shapeRectangle => 'Rectangle';

  @override
  String get shapeEllipse => 'Ellipse';

  @override
  String get textStyle => 'Text style';

  @override
  String get bodyTextStyle => 'Page text style';

  @override
  String get fontSize => 'Font size';

  @override
  String get lineHeight => 'Line height';

  @override
  String get textColor => 'Text color';

  @override
  String get textOpacity => 'Text opacity';

  @override
  String get textAlignLeft => 'Align left';

  @override
  String get textAlignCenter => 'Align center';

  @override
  String get textAlignRight => 'Align right';

  @override
  String get additiveSelection => 'Add to selection';

  @override
  String get arrangeSelection => 'Arrange';

  @override
  String get alignLeft => 'Align left';

  @override
  String get alignHorizontalCenter => 'Center horizontally';

  @override
  String get alignRight => 'Align right';

  @override
  String get alignTop => 'Align top';

  @override
  String get alignVerticalCenter => 'Center vertically';

  @override
  String get alignBottom => 'Align bottom';

  @override
  String get distributeHorizontally => 'Distribute horizontally';

  @override
  String get distributeVertically => 'Distribute vertically';

  @override
  String get bringToFront => 'Bring to front';

  @override
  String get sendToBack => 'Send to back';

  @override
  String get pageBackground => 'Page background';

  @override
  String searchMatchContext(Object snippet) {
    return 'Match context: $snippet';
  }

  @override
  String exportAnnotatedPages(Object n) {
    return 'Annotated pages ($n)';
  }

  @override
  String exportNotePages(Object n) {
    return 'Note pages ($n)';
  }

  @override
  String exportBookmarkedPages(Object n) {
    return 'Bookmarked pages ($n)';
  }

  @override
  String get eraserHighlighterOnly => 'Erase highlighter only';

  @override
  String get eraserSizeSmall => 'Small eraser';

  @override
  String get eraserSizeMedium => 'Medium eraser';

  @override
  String get eraserSizeLarge => 'Large eraser';

  @override
  String get readerHighlightSelection => 'Highlight';

  @override
  String get readerQuoteSelection => 'Quote';

  @override
  String get readerHighlightedNotice => 'Highlighted selection';

  @override
  String get readerQuotedNotice => 'Added quote to page';

  @override
  String readerJumpBack(String page) {
    return 'Back to $page';
  }

  @override
  String get outlineFilterHint => 'Filter contents';

  @override
  String get quickShapeSnapped => 'Snapped to shape';

  @override
  String get brushKind => 'Brush type';

  @override
  String get brushBallpoint => 'Ballpoint';

  @override
  String get brushFountain => 'Fountain pen';

  @override
  String get brushCalligraphy => 'Brush pen';

  @override
  String get brushMarker => 'Marker';

  @override
  String get brushPencil => 'Pencil';

  @override
  String get brushDashed => 'Dashed line';

  @override
  String get readerTheme => 'Reading theme';

  @override
  String get readerThemePaper => 'Paper';

  @override
  String get readerThemeSepia => 'Sepia';

  @override
  String get readerThemeMint => 'Mint';

  @override
  String get readerThemeDark => 'Dark';

  @override
  String get navTabAnnotations => 'Notes';

  @override
  String get annotationsEmptyTitle => 'No annotations yet';

  @override
  String get annotationsEmptyBody =>
      'Highlights, notes, and strokes you add will appear here.';

  @override
  String get copyAnnotationsMarkdown => 'Copy notes as Markdown';

  @override
  String get inkSmoothing => 'Smoothing';

  @override
  String get zoomWindow => 'Zoom window';

  @override
  String get zoomWindowNextLine => 'Next line';

  @override
  String get zoomWindowAdvance => 'Advance right';

  @override
  String get zoomWindowBack => 'Step left';

  @override
  String get recolorStrokes => 'Recolor strokes';

  @override
  String get convertToShape => 'Convert to shape';

  @override
  String get strokeStyle => 'Stroke style';

  @override
  String get rotateSelection => 'Rotate selection';

  @override
  String get pageMargins => 'Page margins';

  @override
  String get marginsPresetNone => 'None';

  @override
  String get marginsPresetRight => 'Right notes';

  @override
  String get marginsPresetBottom => 'Bottom notes';

  @override
  String get marginsPresetWide => 'Wide';

  @override
  String get marginTop => 'Top';

  @override
  String get marginRight => 'Right';

  @override
  String get marginBottom => 'Bottom';

  @override
  String get marginLeft => 'Left';

  @override
  String get exportPdfPreserveText => 'Preserve searchable text';

  @override
  String get exportPdfPreserveTextHint =>
      'Keep original PDF text selectable and searchable';

  @override
  String get epubReflowMode => 'Reflow reading';

  @override
  String get epubFixedMode => 'Fixed page';

  @override
  String get epubThemePaper => 'Paper';

  @override
  String get epubThemeSepia => 'Sepia';

  @override
  String get epubThemeMint => 'Green';

  @override
  String get epubThemeDark => 'Dark';

  @override
  String get scrollAnnotate => 'Scroll annotate';

  @override
  String get scrollBrowse => 'Scroll';

  @override
  String get bgCornell => 'Cornell';

  @override
  String get bgTodo => 'Checklist';

  @override
  String get bgMusic => 'Music staff';

  @override
  String get bgIsometric => 'Isometric';

  @override
  String get splitScreenOpen => 'Split screen';

  @override
  String get splitScreenClose => 'Close split screen';

  @override
  String get splitScreenSwap => 'Swap panes';

  @override
  String splitScreenQuotedNotice(String title) {
    return 'Quoted to $title';
  }

  @override
  String get splitNotesSuffix => 'Notes';

  @override
  String get focusMode => 'Focus mode';

  @override
  String get exitFocusMode => 'Exit focus mode';

  @override
  String get documentDetails => 'Document details';

  @override
  String get documentType => 'Type';

  @override
  String get documentAuthor => 'Author';

  @override
  String get documentAnnotations => 'Annotations';

  @override
  String get navLibrary => 'Library';

  @override
  String get navTodo => 'To Do';

  @override
  String get navMemo => 'Memos';

  @override
  String get todoMyDay => 'My Day';

  @override
  String get todoImportant => 'Important';

  @override
  String get todoPlanned => 'Planned';

  @override
  String get todoAll => 'All';

  @override
  String get todoTasks => 'Tasks';

  @override
  String get todoLists => 'Lists';

  @override
  String get todoNewList => 'New list';

  @override
  String get todoRenameList => 'Rename list';

  @override
  String get todoDeleteList => 'Delete list';

  @override
  String get todoDeleteListConfirm =>
      'Delete this list? Tasks inside can be moved back to Tasks.';

  @override
  String get todoDeleteListAndTasks => 'Delete list and tasks';

  @override
  String get todoKeepTasks => 'Move tasks to Tasks';

  @override
  String get todoListNameHint => 'List name';

  @override
  String get todoAddTaskHint => 'Add a task';

  @override
  String get todoSearchHint => 'Search tasks';

  @override
  String todoCompletedSection(int count) {
    return 'Completed ($count)';
  }

  @override
  String get todoEmptyTitle => 'All clear';

  @override
  String get todoEmptyBody => 'Add a task below to start organizing your day.';

  @override
  String get todoAddToMyDay => 'Add to My Day';

  @override
  String get todoAddedToMyDay => 'Added to My Day';

  @override
  String get todoAddDueDate => 'Add due date';

  @override
  String get todoDueToday => 'Today';

  @override
  String get todoDueTomorrow => 'Tomorrow';

  @override
  String get todoDueNextWeek => 'Next week';

  @override
  String get todoPickDate => 'Pick a date';

  @override
  String get todoClearDate => 'Remove due date';

  @override
  String get todoOverdue => 'Overdue';

  @override
  String get todoSteps => 'Steps';

  @override
  String get todoAddStepHint => 'Add step';

  @override
  String get todoNoteHint => 'Add note';

  @override
  String get todoMoveToList => 'Move to list';

  @override
  String get todoTaskDetail => 'Task details';

  @override
  String get todoDeleteTask => 'Delete task';

  @override
  String todoCreatedOn(String date) {
    return 'Created $date';
  }

  @override
  String get memoTitle => 'Memos';

  @override
  String get memoSearchHint => 'Search memos';

  @override
  String get memoPinnedOnly => 'Pinned';

  @override
  String get memoComposerHint =>
      'Send a memo to yourself (Markdown supported)…';

  @override
  String get memoSend => 'Send';

  @override
  String get memoAddImage => 'Add image';

  @override
  String get memoAddAttachment => 'Add attachment';

  @override
  String get memoMarkdownBar => 'Markdown formatting';

  @override
  String get memoEmptyTitle => 'Talk to yourself';

  @override
  String get memoEmptyBody =>
      'Send quick thoughts, Markdown snippets, images, or files like an IM chat. Tap any bubble to edit full details.';

  @override
  String get memoHasDetail => 'Details';

  @override
  String get memoTapToEditDetail => 'Tap to edit details';

  @override
  String get memoDetailTitle => 'Memo details';

  @override
  String get memoBasicSection => 'Message bubble (Basic)';

  @override
  String get memoDetailSection => 'Detail note';

  @override
  String get memoBasicHint => 'Bubble text (supports Markdown)…';

  @override
  String get memoDetailHint => 'Write full detail notes in Markdown…';

  @override
  String get memoEditMode => 'Edit';

  @override
  String get memoPreviewMode => 'Preview';

  @override
  String get memoPin => 'Pin';

  @override
  String get memoUnpin => 'Unpin';

  @override
  String get memoCopyMarkdown => 'Copy Markdown';

  @override
  String get memoOpenCanvas => 'Open as canvas note';

  @override
  String get memoPromoteToNote => 'Move to Library notes';

  @override
  String get memoPromotedSuccess => 'Moved to Library notes';

  @override
  String get memoDelete => 'Delete memo';

  @override
  String get memoDeleteConfirm =>
      'Delete this memo and all its attachments permanently?';

  @override
  String get memoToday => 'Today';

  @override
  String get memoYesterday => 'Yesterday';

  @override
  String memoImagesCount(int count) {
    return '$count image(s)';
  }

  @override
  String memoFilesCount(int count) {
    return '$count file(s)';
  }

  @override
  String get memoSaved => 'Saved';

  @override
  String get memoSaving => 'Saving…';

  @override
  String get saveToMemo => 'Save to Memo';

  @override
  String get addToTodo => 'Add to To Do';

  @override
  String get savedToMemoNotice => 'Saved to Memos';

  @override
  String get addedToTodoNotice => 'Added to To Do';

  @override
  String get memoCreateTodo => 'Create To Do';

  @override
  String get memoCreatedTodoNotice => 'Created To Do task';

  @override
  String get memoTagsAll => 'All tags';

  @override
  String get memoInsertTag => 'Insert #tag';

  @override
  String get memoLoadEarlier => 'Load earlier memos';

  @override
  String get searchScopeThisTab => 'This tab';

  @override
  String get searchScopeAll => 'All';

  @override
  String get searchSectionDocuments => 'Documents';

  @override
  String get searchSectionTodos => 'To Do';

  @override
  String get searchSectionMemos => 'Memos';

  @override
  String get sourceLinkOpenFailed => 'Linked source is no longer available';

  @override
  String get todoRepeat => 'Repeat';

  @override
  String get todoRepeatNone => 'Never';

  @override
  String get todoRepeatDaily => 'Daily';

  @override
  String get todoRepeatWeekdays => 'Weekdays';

  @override
  String get todoRepeatWeekly => 'Weekly';

  @override
  String get todoRepeatMonthly => 'Monthly';

  @override
  String get todoSuggestions => 'Suggestions';

  @override
  String get todoSuggestionsEmpty => 'You\'re all caught up!';

  @override
  String get paperTone => 'Paper tone';

  @override
  String get paperTonePaper => 'Warm white';

  @override
  String get paperToneIvory => 'Ivory';

  @override
  String get paperToneSage => 'Sage';

  @override
  String get paperToneSlate => 'Dark slate';

  @override
  String get pageMultiSelect => 'Select pages';

  @override
  String get pageBulkDuplicate => 'Duplicate';

  @override
  String get pageBulkDelete => 'Delete';

  @override
  String get inlineEditExpand => 'Full editor';

  @override
  String get memoSketchAction => 'Sketch';

  @override
  String get memoSketchTitle => 'Quick sketch';

  @override
  String get memoSketchDone => 'Attach sketch';

  @override
  String get memoSketchClear => 'Clear';

  @override
  String get pastedFromClipboard => 'Pasted text from clipboard';

  @override
  String get studyHubTitle => 'Study';

  @override
  String studyDueCount(int count) {
    return '$count due';
  }

  @override
  String get studyAllCaughtUp => 'All caught up for now!';

  @override
  String get studyNoCardsYet =>
      'Capture flashcards from books, notes, or memos to review with spaced repetition.';

  @override
  String get studyNewCard => 'New card';

  @override
  String get studyCardFront => 'Front (Question / Prompt)';

  @override
  String get studyCardBack => 'Back (Answer / Formula)';

  @override
  String get studyCardDeck => 'Deck (optional)';

  @override
  String get studyShowAnswer => 'Show answer';

  @override
  String get studyRateAgain => 'Again';

  @override
  String get studyRateHard => 'Hard';

  @override
  String get studyRateGood => 'Good';

  @override
  String get studyRateEasy => 'Easy';

  @override
  String studyStreakLabel(int days) {
    return '${days}d streak';
  }

  @override
  String studyTotalReviews(int count) {
    return '$count reviews';
  }

  @override
  String get studyAddFlashcard => 'Make flashcard';

  @override
  String get studyFlashcardAdded => 'Added to Study flashcards';

  @override
  String get studyActivityHeatmap => '12-week activity';

  @override
  String get studyAllDecks => 'All decks';

  @override
  String get readerSmartCrop => 'Fit text width';

  @override
  String get readerSmartCropUnavailable =>
      'No text bounds available on this page';

  @override
  String get brushTape => 'Study tape';

  @override
  String get tapeRevealAll => 'Reveal tape';

  @override
  String get tapeCoverAll => 'Cover tape';

  @override
  String get toolLaser => 'Laser pointer';

  @override
  String get focusTimerTitle => 'Focus timer';

  @override
  String get focusTimerStart => 'Start';

  @override
  String get focusTimerPause => 'Pause';

  @override
  String get focusTimerResume => 'Resume';

  @override
  String get focusTimerReset => 'Reset';

  @override
  String get focusTimerDone => 'Focus session complete!';

  @override
  String get memoRediscoverTitle => 'Rediscover';

  @override
  String get memoRediscoverShuffle => 'Another memo';

  @override
  String get commandPaletteTitle => 'Quick Jump & Commands';

  @override
  String get commandPaletteHint =>
      'Type a command or search documents, memos, tasks…';

  @override
  String get commandPaletteEmpty => 'No matching commands or items';

  @override
  String get studyExportTsv => 'Copy as Anki TSV';

  @override
  String get studyImportTsv => 'Import Anki TSV';

  @override
  String get studyImportTsvHint =>
      'Paste tab-separated lines: Front<TAB>Back<TAB>Deck';

  @override
  String studyImportedCount(int count) {
    return 'Imported $count flashcards';
  }

  @override
  String get exportPdfTapeMode => 'Study tape';

  @override
  String get exportPdfTapeCovered => 'Quiz (covered)';

  @override
  String get exportPdfTapeRevealed => 'Answer key';

  @override
  String get exportPdfTapeHidden => 'Clean print';

  @override
  String get readerLayoutSpread => '2-page spread';

  @override
  String get readerSpreadCoverSolo => 'Single cover page';

  @override
  String readerEtaMinutes(int minutes) {
    return '~$minutes min left';
  }

  @override
  String get readerEtaLessThanMin => '< 1 min left';

  @override
  String get stampsTitle => 'Stamps & diagrams';

  @override
  String get stampsBuiltIn => 'Built-in';

  @override
  String get stampsCustom => 'My stamps';

  @override
  String get stampsEmptyCustom =>
      'Select strokes with Lasso and choose \"Save as stamp\" to build your library.';

  @override
  String get stampSaveSelection => 'Save as stamp';

  @override
  String get stampNameHint => 'Stamp name';

  @override
  String get stampSavedNotice => 'Saved to My stamps';

  @override
  String get stampDelete => 'Delete stamp';

  @override
  String get stampLimitReached => 'Up to 12 custom stamps supported';

  @override
  String get stampStar => 'Star';

  @override
  String get stampImportant => 'Important';

  @override
  String get stampQuestion => 'Question';

  @override
  String get stampCheck => 'Check';

  @override
  String get stampCallout => 'Callout';

  @override
  String get stampBracket => 'Bracket';

  @override
  String get stampAxes => '2D Axes';

  @override
  String get stampVenn => 'Venn';

  @override
  String get stampDiamond => 'Flowchart';

  @override
  String get stampRightTriangle => 'Right triangle';

  @override
  String get navTabLinks => 'Links';

  @override
  String get backlinksTitle => 'Knowledge links';

  @override
  String get backlinksAllPages => 'All pages';

  @override
  String backlinksThisPage(String label) {
    return 'Page $label';
  }

  @override
  String get backlinksEmpty =>
      'Select text in Reader to create linked Memos, Flashcards, or Tasks — they will appear here automatically.';

  @override
  String get backlinksFlashcards => 'Flashcards';

  @override
  String get backlinksMemos => 'Memos';

  @override
  String get backlinksTodos => 'Tasks';

  @override
  String backlinksReviewCards(int count) {
    return 'Review $count cards';
  }

  @override
  String get harvestDigestCopy => 'Copy highlights Markdown';

  @override
  String get harvestFlashcards => 'Harvest flashcards';

  @override
  String get harvestDialogTitle => 'Harvest flashcards from annotations';

  @override
  String get harvestEmpty =>
      'Highlight PDF text or draw Study Tape over key terms to auto-generate flashcards.';

  @override
  String harvestCreateSelected(int count) {
    return 'Create $count cards';
  }

  @override
  String harvestCreatedCount(int count) {
    return 'Created $count linked flashcards';
  }

  @override
  String get harvestBadgeTape => 'Study tape';

  @override
  String get harvestBadgeHighlight => 'Highlight';

  @override
  String get toolRuler => 'Ruler';

  @override
  String get rulerHide => 'Hide ruler';

  @override
  String get mathComposerToggle => 'Formulas';

  @override
  String get mathCatCommon => 'Basic';

  @override
  String get mathCatCalculus => 'Calculus';

  @override
  String get mathCatAlgebra => 'Matrices';

  @override
  String get mathCatGreek => 'Greek';

  @override
  String get mathCatRelations => 'Symbols';

  @override
  String markdownStatsSummary(int words, int minutes) {
    return '$words words · ~$minutes min';
  }

  @override
  String markdownHeadingsCount(int count) {
    return '$count headings';
  }

  @override
  String get workspaceHealthTitle => 'Storage & health';

  @override
  String get workspaceHealthOk => 'Database integrity verified';

  @override
  String get workspaceHealthIssue => 'Integrity warning detected';

  @override
  String get workspaceHealthBooks => 'Books';

  @override
  String get workspaceHealthNotes => 'Notes';

  @override
  String get workspaceHealthCatalog => 'Index & WAL';

  @override
  String get workspaceHealthOptimize => 'Optimize storage';

  @override
  String workspaceHealthOptimized(String saved) {
    return 'Storage optimized ($saved reclaimed)';
  }

  @override
  String get coverStudioTitle => 'Customize cover';

  @override
  String get coverStylePagePreview => 'Page 1';

  @override
  String get coverStyleClassic => 'Classic';

  @override
  String get coverStyleBand => 'Band';

  @override
  String get coverStyleLinen => 'Linen';

  @override
  String get coverStyleMinimal => 'Minimal';

  @override
  String get coverStyleLeather => 'Journal';

  @override
  String get vaultBackupTitle => 'Local vault backup';

  @override
  String get vaultBackupExport => 'Export backup';

  @override
  String get vaultBackupRestore => 'Restore backup';

  @override
  String vaultBackupExportSuccess(int count, String size) {
    return 'Backup saved ($count docs, $size)';
  }

  @override
  String get vaultBackupRestoreTitle => 'Restore workspace backup?';

  @override
  String vaultBackupRestoreBody(int count, String size) {
    return 'This backup contains $count documents ($size). Your current workspace will be safely archived before restoring.';
  }

  @override
  String get vaultBackupRestoreConfirm => 'Restore';

  @override
  String vaultBackupRestoreSuccess(int count) {
    return 'Workspace restored ($count docs)';
  }

  @override
  String get vaultBackupInvalid => 'Invalid or corrupted backup file';

  @override
  String get knowledgeGraphTitle => 'Knowledge graph';

  @override
  String get knowledgeGraphEmpty =>
      'Link notes with [[Title]], memos, or #tags to grow your graph';

  @override
  String get knowledgeGraphFilterAll => 'All';

  @override
  String get knowledgeGraphFilterTags => 'Tags';

  @override
  String get knowledgeGraphFilterDecks => 'Decks';

  @override
  String knowledgeGraphConnections(int count) {
    return '$count links';
  }

  @override
  String get knowledgeGraphOpenNode => 'Open';

  @override
  String get knowledgeGraphRecenter => 'Recenter view';

  @override
  String get knowledgeGraphSearchHint => 'Filter graph nodes…';

  @override
  String get knowledgeGraphLocalOnly => '1-hop local';

  @override
  String get wikiLinkCreateTitle => 'Create linked note?';

  @override
  String wikiLinkCreateBody(String title) {
    return 'No note titled \"$title\" exists yet. Create and open it now?';
  }

  @override
  String wikiLinkNotFound(String title) {
    return 'Note \"$title\" not found';
  }

  @override
  String get backlinksMentions => 'Wiki-Link Mentions';

  @override
  String get copyPageLink => 'Copy page link';

  @override
  String get pageLinkCopied => 'Page link copied';

  @override
  String get wikiLinkPeekOpenInSplit => 'Split view';

  @override
  String get wikiLinkPeekCreate => 'Create note';

  @override
  String get wikiLinkPeekMissing => 'This note does not exist yet.';

  @override
  String get wikiLinkPeekEmpty => 'No text preview on this page yet.';

  @override
  String wikiLinkPeekPageBadge(int page, int total) {
    return 'Page $page of $total';
  }

  @override
  String get pinToStudyBoard => 'Pin to Study Board';

  @override
  String get pinnedToStudyBoard => 'Pinned to Study Board';

  @override
  String get studyBoardSuffix => 'Study Board';

  @override
  String get connectSelectedCards => 'Connect cards';

  @override
  String connectedCardsNotice(int count) {
    return 'Connected $count link(s)';
  }

  @override
  String get copySelectionOutline => 'Copy outline';

  @override
  String get selectionOutlineCopied => 'Synthesis outline copied';

  @override
  String get flashcardsFromSelection => 'Make flashcards';

  @override
  String flashcardsCreatedFromCards(int count) {
    return 'Created $count flashcard(s)';
  }

  @override
  String get clipRegionToStudyBoard => 'Clip region to Study Board';

  @override
  String get regionSnapshotTitle => 'Clip region';

  @override
  String get regionSnapshotHint =>
      'Drag corners to frame a diagram, equation, or passage';

  @override
  String get autoArrangeCards => 'Auto-arrange';

  @override
  String autoArrangedNotice(int count) {
    return 'Arranged $count card(s)';
  }

  @override
  String get studyScratchpad => 'Scratchpad';

  @override
  String get studyScratchpadClear => 'Clear';

  @override
  String get studyScratchpadHint => 'Write your answer here…';

  @override
  String get studyCramMode => 'Exam cram';

  @override
  String get studyCramExit => 'Exit cram';

  @override
  String get studyCramAgain => 'Practice again';

  @override
  String get studyCramGotIt => 'Got it';

  @override
  String studyCramProgress(int done, int total) {
    return '$done / $total practiced';
  }

  @override
  String get studyBrowseCards => 'Browse cards';

  @override
  String get studyBrowseSearchHint => 'Search flashcards…';

  @override
  String get studyEditCard => 'Edit flashcard';

  @override
  String get studyCardUpdated => 'Flashcard updated';

  @override
  String get studyOcclusionCaptionHint => 'Caption / notes (diagram preserved)';

  @override
  String get studyClozeButton => 'Cloze';

  @override
  String studyClozeCountBadge(int count) {
    return 'Generates $count cloze card(s)';
  }

  @override
  String get studyClozeExtraBackHint => 'Extra notes (optional for Cloze)';

  @override
  String studyMasteredLabel(int count) {
    return 'Mastered $count';
  }

  @override
  String studyLearningLabel(int count) {
    return 'Learning $count';
  }

  @override
  String studyNewLabel(int count) {
    return 'New $count';
  }

  @override
  String get studyForecast7d => '7-day due forecast';

  @override
  String get studyCramFilterAll => 'All shuffled';

  @override
  String get studyCramFilterWeakest => 'Weakest first';

  @override
  String get studyCramFilterDueSoon => 'Due ≤ 7d';

  @override
  String get studyCramFilterEmpty => 'No cards match this cram filter';

  @override
  String studyClozeBlankHint(String hint) {
    return 'Blank: $hint';
  }

  @override
  String get studyClozeHiddenBlank => 'Hidden blank';

  @override
  String get studySwapFrontBack => 'Swap front & back';

  @override
  String get studySchedulerSettings => 'Memory scheduler';

  @override
  String get studySchedulerFsrs => 'FSRS-5 (Recommended)';

  @override
  String get studySchedulerSm2 => 'SM-2 (Classic)';

  @override
  String studyDesiredRetention(int percent) {
    return 'Target retention: $percent%';
  }

  @override
  String get studyFsrsDescription =>
      'FSRS-5 models each card\'s memory stability and difficulty to cut reviews by ~25% at the same retention.';

  @override
  String get studyImportApkg => 'Import Anki deck (.apkg)';

  @override
  String get studyExportApkg => 'Export Anki deck (.apkg)';

  @override
  String studyExportApkgSuccess(int count) {
    return 'Exported $count card(s) to Anki .apkg';
  }

  @override
  String studyAvgRetention(int percent) {
    return 'Recall $percent%';
  }

  @override
  String get errorUnsupportedApkgFormat =>
      'This Anki package uses the newer .anki21b format. Re-export from Anki with legacy 2.1 compatibility checked.';

  @override
  String get studySchedulerReadOnlyHint =>
      'Workspace is read-only — changes apply to this session only.';

  @override
  String get synthesizeMindmap => 'Synthesize Mindmap';

  @override
  String get synthesizeMindmapTitle => 'Book-to-Mindmap Studio';

  @override
  String synthesizeMindmapSummary(int chapters, int excerpts) {
    return 'Build an interactive Mindmap on your Study Board from $chapters chapter(s) and $excerpts highlight/note(s).';
  }

  @override
  String get synthesizeMindmapPopulatedOnly => 'Populated chapters only';

  @override
  String get synthesizeMindmapPopulatedOnlyHint =>
      'Skip chapters without highlights or notes';

  @override
  String synthesizeMindmapAdded(int nodes) {
    return 'Synced $nodes mindmap node(s) to Study Board';
  }

  @override
  String get synthesizeMindmapUpToDate =>
      'Study Board mindmap is already up to date';

  @override
  String synthesizeMindmapPagesGroup(int start, int end) {
    return 'Pages $start–$end';
  }

  @override
  String synthesizeMindmapPageGroupedSummary(int excerpts) {
    return 'Group $excerpts highlight/note(s) by page range into an interactive Mindmap on your Study Board.';
  }

  @override
  String get synthesizeMindmapEmptyNotice =>
      'No chapters or text highlights/notes were found to map yet. Add a text highlight or margin note first.';

  @override
  String get errorLayerLocked =>
      'All layers on the Study Board are locked or hidden.';

  @override
  String get mindmapAddChild => 'Add child card';

  @override
  String get mindmapAddSibling => 'Add sibling card';

  @override
  String get mindmapSelectBranch => 'Select branch';

  @override
  String get mindmapRelayoutTree => 'Re-layout mindmap';

  @override
  String mindmapRelayoutDone(int count) {
    return 'Re-laid out $count mindmap node(s)';
  }

  @override
  String mindmapCollapseBranch(int count) {
    return 'Collapse branch ($count)';
  }

  @override
  String mindmapExpandBranch(int count) {
    return 'Expand branch ($count)';
  }

  @override
  String get mindmapExpandAll => 'Expand all branches';

  @override
  String mindmapBranchSelected(int count) {
    return 'Selected $count node(s) in branch';
  }

  @override
  String get cardTintAction => 'Card tint';

  @override
  String get cardTintNone => 'Transparent';

  @override
  String get cardTintPaper => 'Paper card';

  @override
  String get cardTintAmber => 'Warm amber';

  @override
  String get cardTintSage => 'Sage green';

  @override
  String get cardTintSky => 'Sky blue';

  @override
  String get cardTintLavender => 'Lavender';

  @override
  String get cardTintRose => 'Soft rose';

  @override
  String get noteSearchHint => 'Find in document…';

  @override
  String get spatialMinimap => 'Spatial minimap';

  @override
  String get todoFromNotes => 'From Notes';

  @override
  String get todoFromNotesEmpty => 'No checklist tasks in notes or memos';

  @override
  String get todoFromNotesEmptyBody =>
      'Write - [ ] tasks on any Note, Study Board card, or Memo and they appear here with 2-way sync.';

  @override
  String get todoJumpToSource => 'Open source';

  @override
  String cockpitDueCards(int count) {
    return '$count due';
  }

  @override
  String get cockpitAllCaughtUp => 'All caught up';

  @override
  String get cockpitReviewTitle => 'FSRS-5 Review';

  @override
  String get cockpitNoteTasksTitle => 'Note & Memo Tasks';

  @override
  String cockpitOpenCount(int count) {
    return '$count open';
  }

  @override
  String get cockpitContinueReading => 'Continue Reading';

  @override
  String get mindmapPresent => 'Present & Active Recall';

  @override
  String get mindmapRecallMode => 'Active-recall veil (Feynman mode)';

  @override
  String get mindmapTapToRecall => 'Tap to recall';

  @override
  String get mindmapRevealCard => 'Reveal';

  @override
  String get mindmapPrevStep => 'Previous step';

  @override
  String get mindmapNextStep => 'Next';

  @override
  String get mindmapGenerateQuiz => 'Generate FSRS-5 Quiz';

  @override
  String mindmapQuizCreated(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Created $count FSRS-5 flashcards from Mindmap',
      one: 'Created 1 FSRS-5 flashcard from Mindmap',
    );
    return '$_temp0';
  }

  @override
  String get mindmapQuizUpToDate =>
      'All Mindmap quiz cards are already in your deck';

  @override
  String get mindmapQuizStudyNow => 'Study Now';

  @override
  String get shapeDoubleArrow => 'Double arrow';

  @override
  String get shapeRoundedRect => 'Rounded rectangle';

  @override
  String get shapeDiamond => 'Diamond';

  @override
  String get shapeTriangle => 'Triangle';

  @override
  String get scribbleToErase => 'Scribble to erase';

  @override
  String get scribbleToEraseSubtitle =>
      'Scratch back-and-forth over ink to erase without switching tools';

  @override
  String scribbleErased(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Erased $count strokes',
      one: 'Erased 1 stroke',
    );
    return '$_temp0';
  }

  @override
  String get smartStraightHighlighter => 'Straighten highlighter';

  @override
  String get smartStraightHighlighterSubtitle =>
      'Snap horizontal & vertical highlight lines cleanly on lift';

  @override
  String get strokeStyleAction => 'Ink color & width';

  @override
  String get paletteModeAll => 'All';

  @override
  String get paletteModeActions => '> Actions';

  @override
  String get paletteModeOutline => '# Outline';

  @override
  String get paletteModeCards => '? Cards';

  @override
  String get paletteModeTasks => '@ Tasks';

  @override
  String get paletteSectionRecent => 'Recent';

  @override
  String get paletteSectionActiveDoc => 'Current document';

  @override
  String get paletteSectionBookmarks => 'Bookmark';

  @override
  String get paletteSectionFlashcards => 'Flashcard';

  @override
  String get paletteNoMatches => 'No matching commands, notes, or tasks';

  @override
  String get paletteCycleTheme => 'Cycle reading theme';

  @override
  String get paletteToggleReaderLayout => 'Switch reading layout';

  @override
  String get paletteFitContent => 'Fit canvas to content';

  @override
  String get paletteImageOcclusionCard => 'Image occlusion card';

  @override
  String get companionPeekTitle => 'Companion Notes';

  @override
  String get companionPeekOpenFull => 'Open board';

  @override
  String get companionPeekEmpty =>
      'Jot a quick note or - [ ] task below — it automatically links back to this exact page.';

  @override
  String companionPeekInputHint(String page) {
    return 'Note for p. $page…';
  }

  @override
  String get companionPeekSave => 'Pin to companion board';

  @override
  String get digestStudioTitle => 'Knowledge Digest & #Tags';

  @override
  String get digestDailyEchoes => 'Today\'s Echoes';

  @override
  String get digestShuffle => 'Shuffle echoes';

  @override
  String get digestSearchHint => 'Filter highlights, notes, or #tags…';

  @override
  String get digestEmpty => 'No highlights, cards, or #tagged notes match yet.';

  @override
  String get digestCockpitTitle => 'Daily Echoes';

  @override
  String get digestCockpitSubtitle => 'Highlights & #tags';

  @override
  String get digestFlashcardPrompt => 'Recall this note';

  @override
  String get digestFlashcardCreated => 'Added to FSRS-5 review deck';

  @override
  String get audioNotesTitle => 'Audio Notes';

  @override
  String get audioRecord => 'Record';

  @override
  String get audioStopSave => 'Stop & save';

  @override
  String get audioPlay => 'Play';

  @override
  String get audioPause => 'Pause';

  @override
  String get audioSpeed => 'Playback speed';

  @override
  String audioSyncedStrokes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count synced notes',
      one: '1 synced note',
    );
    return '$_temp0';
  }

  @override
  String get audioEmpty =>
      'Record voice notes while writing — tap any stroke during playback to jump straight to that moment.';

  @override
  String get audioUnsupported =>
      'Audio recording is supported on Android devices.';

  @override
  String get audioPermissionDenied =>
      'Microphone permission is required to record audio notes.';

  @override
  String audioDefaultTitle(int number) {
    return 'Recording $number';
  }

  @override
  String get audioDeleteConfirm => 'Delete this recording?';

  @override
  String get insightsTitle => 'Study & Reading Insights';

  @override
  String get insightsCockpitTitle => 'Insights';

  @override
  String get insightsCockpitSubtitle => 'Heatmap & goals';

  @override
  String insightsStreakDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count day streak',
      one: '1 day streak',
      zero: 'Start today',
    );
    return '$_temp0';
  }

  @override
  String insightsBestStreak(int count) {
    return 'Best ${count}d';
  }

  @override
  String get insightsTodayRings => 'Today\'s Goals';

  @override
  String get insightsFocusMinutes => 'Focus';

  @override
  String get insightsReviewsCount => 'Reviews';

  @override
  String get insightsPagesRead => 'Pages';

  @override
  String get insightsAudioMinutes => 'Audio';

  @override
  String get insightsHeatmapTitle => '12-Week Activity';

  @override
  String get insightsHeatmapHint => 'Tap any day to inspect activity';

  @override
  String get insightsActiveBooks => 'Reading Progress & ETA';

  @override
  String get insightsNoBooks =>
      'Import a PDF or EPUB to track reading progress and finish ETA.';

  @override
  String insightsPagesLeft(int count, int minutes) {
    return '$count pages left · ~$minutes min';
  }

  @override
  String get insightsKnowledgeAudio => 'Retention & Audio Studio';

  @override
  String insightsAudioSummary(int sessions, int minutes) {
    return '$sessions voice notes · $minutes min recorded';
  }

  @override
  String get insightsCopyWeeklyReport => 'Copy weekly report';

  @override
  String get insightsWeeklyReportCopied => 'Weekly Markdown report copied';

  @override
  String get insightsDailyGoalPreset => 'Daily goal';

  @override
  String get splitEmptyPickerTitle => 'Open in split view';

  @override
  String get splitCreateCompanionNote => 'New companion note';

  @override
  String get settingsGestures => 'Gestures';

  @override
  String get multiFingerGestures => 'Multi-finger undo & redo';

  @override
  String get multiFingerGesturesSubtitle =>
      'Two-finger tap to undo, three-finger tap to redo';

  @override
  String get quickShapeGesture => 'QuickShape';

  @override
  String get quickShapeGestureSubtitle =>
      'Pause at the end of a stroke to snap into a clean shape';

  @override
  String get openInBrowser => 'Open';

  @override
  String get openExternalLinkFailed => 'Could not open link in browser.';

  @override
  String get captureSendToNote => 'Send to note / board';

  @override
  String get captureTabMemo => 'Memo';

  @override
  String get captureTabTodo => 'To Do';

  @override
  String get captureTabNote => 'Note / Board';

  @override
  String captureIncludeLink(String link) {
    return 'Link $link';
  }

  @override
  String get captureQuoteFormat => 'Quote';

  @override
  String get captureMemoHint =>
      'Add your thought, edit the quote, or type #tag…';

  @override
  String get captureTagHint => 'Add tag (no spaces)';

  @override
  String get captureTagConflictHint =>
      'Tags omit spaces & Markdown symbols so they never clash with # headings';

  @override
  String get captureTodoTitleLabel => 'Task title';

  @override
  String get captureTodoNoteLabel => 'Notes & excerpt';

  @override
  String get captureTodoListLabel => 'List';

  @override
  String get captureDueNone => 'No due date';

  @override
  String get captureDueTomorrow => 'Tomorrow';

  @override
  String get captureTargetDocLabel => 'Destination';

  @override
  String get captureCurrentSplitBadge => 'Split';

  @override
  String get captureNewNote => 'New note';

  @override
  String get captureNewBoard => 'New canvas';

  @override
  String get captureNoteBodyLabel => 'Card content (Markdown)';

  @override
  String get captureSendButton => 'Save';

  @override
  String captureSentToNote(String title) {
    return 'Added to \"$title\"';
  }

  @override
  String get captureNoNotesYet =>
      'No notes or canvases yet — create one below.';

  @override
  String get captureSelection => 'Collect to Memo / To Do / Note';

  @override
  String get clipRegionToClipboard => 'Clip region to clipboard';

  @override
  String get clippedToClipboardNotice => 'Screenshot copied to clipboard';

  @override
  String get readerSpreadRequiresWide =>
      'Two-page spread requires landscape or a wider screen';

  @override
  String get readerLayoutPagedShort => 'Paged';

  @override
  String get readerLayoutScrollShort => 'Scroll';

  @override
  String get readerLayoutSpreadShort => 'Spread';

  @override
  String infiniteSheetLabel(int current, int total) {
    return 'Sheet $current / $total';
  }

  @override
  String get infiniteAddSheet => 'New sheet';

  @override
  String get infiniteSheetsTitle => 'Sheets';

  @override
  String infiniteSheetDefaultName(int index) {
    return 'Sheet $index';
  }

  @override
  String get renameSheet => 'Rename sheet';

  @override
  String get renamePage => 'Rename page';

  @override
  String get sheetNameHint => 'Sheet name (leave empty for default)';

  @override
  String get infiniteResetOrigin => 'Back to top-left origin';
}
