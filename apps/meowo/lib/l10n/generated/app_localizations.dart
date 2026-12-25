import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'Meowo'**
  String get appTitle;

  /// No description provided for @library.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get library;

  /// No description provided for @settings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @confirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm'**
  String get confirm;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @done.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get done;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @more.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get more;

  /// No description provided for @rename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get rename;

  /// No description provided for @create.
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get create;

  /// No description provided for @move.
  ///
  /// In en, this message translates to:
  /// **'Move'**
  String get move;

  /// No description provided for @open.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get open;

  /// No description provided for @export.
  ///
  /// In en, this message translates to:
  /// **'Export'**
  String get export;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retry;

  /// No description provided for @reset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get reset;

  /// No description provided for @apply.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get apply;

  /// No description provided for @back.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back;

  /// No description provided for @untitled.
  ///
  /// In en, this message translates to:
  /// **'Untitled'**
  String get untitled;

  /// No description provided for @allDocuments.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get allDocuments;

  /// No description provided for @favorites.
  ///
  /// In en, this message translates to:
  /// **'Favorites'**
  String get favorites;

  /// No description provided for @trash.
  ///
  /// In en, this message translates to:
  /// **'Trash'**
  String get trash;

  /// No description provided for @folders.
  ///
  /// In en, this message translates to:
  /// **'Folders'**
  String get folders;

  /// No description provided for @newFolder.
  ///
  /// In en, this message translates to:
  /// **'New folder'**
  String get newFolder;

  /// No description provided for @folderName.
  ///
  /// In en, this message translates to:
  /// **'Folder name'**
  String get folderName;

  /// No description provided for @renameFolder.
  ///
  /// In en, this message translates to:
  /// **'Rename folder'**
  String get renameFolder;

  /// No description provided for @deleteFolder.
  ///
  /// In en, this message translates to:
  /// **'Delete folder'**
  String get deleteFolder;

  /// No description provided for @deleteFolderBody.
  ///
  /// In en, this message translates to:
  /// **'Documents in this folder move to Unclassified; child folders move to the folder above.'**
  String get deleteFolderBody;

  /// No description provided for @folderDepthLimit.
  ///
  /// In en, this message translates to:
  /// **'Folders can be nested up to three levels.'**
  String get folderDepthLimit;

  /// No description provided for @noDocuments.
  ///
  /// In en, this message translates to:
  /// **'Nothing here yet'**
  String get noDocuments;

  /// No description provided for @noDocumentsBody.
  ///
  /// In en, this message translates to:
  /// **'Create a note or import a PDF, EPUB, or Markdown file to get started.'**
  String get noDocumentsBody;

  /// No description provided for @noSearchResults.
  ///
  /// In en, this message translates to:
  /// **'No matching documents'**
  String get noSearchResults;

  /// No description provided for @noSearchResultsBody.
  ///
  /// In en, this message translates to:
  /// **'Try a different title or keyword.'**
  String get noSearchResultsBody;

  /// No description provided for @noTrash.
  ///
  /// In en, this message translates to:
  /// **'Trash is empty'**
  String get noTrash;

  /// No description provided for @noTrashBody.
  ///
  /// In en, this message translates to:
  /// **'Deleted documents appear here.'**
  String get noTrashBody;

  /// No description provided for @newDocument.
  ///
  /// In en, this message translates to:
  /// **'Add'**
  String get newDocument;

  /// No description provided for @newPaged.
  ///
  /// In en, this message translates to:
  /// **'Paged note'**
  String get newPaged;

  /// No description provided for @newInfinite.
  ///
  /// In en, this message translates to:
  /// **'Infinite canvas'**
  String get newInfinite;

  /// No description provided for @importPdf.
  ///
  /// In en, this message translates to:
  /// **'Import PDF'**
  String get importPdf;

  /// No description provided for @importEpub.
  ///
  /// In en, this message translates to:
  /// **'Import EPUB'**
  String get importEpub;

  /// No description provided for @importMarkdown.
  ///
  /// In en, this message translates to:
  /// **'Import Markdown'**
  String get importMarkdown;

  /// No description provided for @importMeowo.
  ///
  /// In en, this message translates to:
  /// **'Import .meowo package'**
  String get importMeowo;

  /// No description provided for @searchHint.
  ///
  /// In en, this message translates to:
  /// **'Search documents'**
  String get searchHint;

  /// No description provided for @sortBy.
  ///
  /// In en, this message translates to:
  /// **'Sort'**
  String get sortBy;

  /// No description provided for @sortUpdated.
  ///
  /// In en, this message translates to:
  /// **'Recently updated'**
  String get sortUpdated;

  /// No description provided for @sortCreated.
  ///
  /// In en, this message translates to:
  /// **'Recently created'**
  String get sortCreated;

  /// No description provided for @sortTitle.
  ///
  /// In en, this message translates to:
  /// **'Title A–Z'**
  String get sortTitle;

  /// No description provided for @select.
  ///
  /// In en, this message translates to:
  /// **'Select'**
  String get select;

  /// No description provided for @selectAll.
  ///
  /// In en, this message translates to:
  /// **'Select all'**
  String get selectAll;

  /// No description provided for @clearSelection.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get clearSelection;

  /// No description provided for @selectedCount.
  ///
  /// In en, this message translates to:
  /// **'{n} selected'**
  String selectedCount(Object n);

  /// No description provided for @docCount.
  ///
  /// In en, this message translates to:
  /// **'{n} documents'**
  String docCount(Object n);

  /// No description provided for @memoCount.
  ///
  /// In en, this message translates to:
  /// **'{n} memos'**
  String memoCount(Object n);

  /// No description provided for @todoCount.
  ///
  /// In en, this message translates to:
  /// **'{n} tasks'**
  String todoCount(Object n);

  /// No description provided for @moveToFolder.
  ///
  /// In en, this message translates to:
  /// **'Move to folder'**
  String get moveToFolder;

  /// No description provided for @unclassified.
  ///
  /// In en, this message translates to:
  /// **'Unclassified'**
  String get unclassified;

  /// No description provided for @moveToTrash.
  ///
  /// In en, this message translates to:
  /// **'Move to trash'**
  String get moveToTrash;

  /// No description provided for @moveToTrashBody.
  ///
  /// In en, this message translates to:
  /// **'{n} document(s) will be moved to Trash.'**
  String moveToTrashBody(Object n);

  /// No description provided for @restore.
  ///
  /// In en, this message translates to:
  /// **'Restore'**
  String get restore;

  /// No description provided for @deleteForever.
  ///
  /// In en, this message translates to:
  /// **'Delete permanently'**
  String get deleteForever;

  /// No description provided for @deleteForeverBody.
  ///
  /// In en, this message translates to:
  /// **'This cannot be undone.'**
  String get deleteForeverBody;

  /// No description provided for @emptyTrash.
  ///
  /// In en, this message translates to:
  /// **'Empty trash'**
  String get emptyTrash;

  /// No description provided for @emptyTrashBody.
  ///
  /// In en, this message translates to:
  /// **'Permanently delete {n} document(s)?'**
  String emptyTrashBody(Object n);

  /// No description provided for @favorite.
  ///
  /// In en, this message translates to:
  /// **'Favorite'**
  String get favorite;

  /// No description provided for @unfavorite.
  ///
  /// In en, this message translates to:
  /// **'Remove favorite'**
  String get unfavorite;

  /// No description provided for @exportSnapshot.
  ///
  /// In en, this message translates to:
  /// **'Export .meowo copy'**
  String get exportSnapshot;

  /// No description provided for @kindPaged.
  ///
  /// In en, this message translates to:
  /// **'Note'**
  String get kindPaged;

  /// No description provided for @kindInfinite.
  ///
  /// In en, this message translates to:
  /// **'Canvas'**
  String get kindInfinite;

  /// No description provided for @kindBook.
  ///
  /// In en, this message translates to:
  /// **'Book'**
  String get kindBook;

  /// No description provided for @viewGrid.
  ///
  /// In en, this message translates to:
  /// **'Grid view'**
  String get viewGrid;

  /// No description provided for @viewList.
  ///
  /// In en, this message translates to:
  /// **'List view'**
  String get viewList;

  /// No description provided for @epubTypography.
  ///
  /// In en, this message translates to:
  /// **'Reading settings'**
  String get epubTypography;

  /// No description provided for @pageCount.
  ///
  /// In en, this message translates to:
  /// **'{n} pages'**
  String pageCount(Object n);

  /// No description provided for @importingTitle.
  ///
  /// In en, this message translates to:
  /// **'Importing {label}…'**
  String importingTitle(Object label);

  /// No description provided for @importPhaseReading.
  ///
  /// In en, this message translates to:
  /// **'Reading file'**
  String get importPhaseReading;

  /// No description provided for @importPhaseRendering.
  ///
  /// In en, this message translates to:
  /// **'Rendering pages'**
  String get importPhaseRendering;

  /// No description provided for @importPhaseSaving.
  ///
  /// In en, this message translates to:
  /// **'Saving pages'**
  String get importPhaseSaving;

  /// No description provided for @importPhaseDone.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get importPhaseDone;

  /// No description provided for @importKeepOpen.
  ///
  /// In en, this message translates to:
  /// **'Import runs in the background. Keep the app open.'**
  String get importKeepOpen;

  /// No description provided for @importPagesProgress.
  ///
  /// In en, this message translates to:
  /// **'{completed} / {total}'**
  String importPagesProgress(Object completed, Object total);

  /// No description provided for @importManyPagesTitle.
  ///
  /// In en, this message translates to:
  /// **'Large book'**
  String get importManyPagesTitle;

  /// No description provided for @importManyPagesBody.
  ///
  /// In en, this message translates to:
  /// **'This book has {pageCount} pages. Importing may take a while and use disk space.'**
  String importManyPagesBody(Object pageCount);

  /// No description provided for @importContinue.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get importContinue;

  /// No description provided for @importBatchSuccess.
  ///
  /// In en, this message translates to:
  /// **'Imported {count} documents'**
  String importBatchSuccess(int count);

  /// No description provided for @importBatchPartial.
  ///
  /// In en, this message translates to:
  /// **'Imported {succeeded} of {total} documents ({failed} failed)'**
  String importBatchPartial(int succeeded, int total, int failed);

  /// No description provided for @passwordTitle.
  ///
  /// In en, this message translates to:
  /// **'Password required'**
  String get passwordTitle;

  /// No description provided for @passwordHint.
  ///
  /// In en, this message translates to:
  /// **'Enter the PDF password'**
  String get passwordHint;

  /// No description provided for @passwordInvalid.
  ///
  /// In en, this message translates to:
  /// **'Incorrect password. Try again.'**
  String get passwordInvalid;

  /// No description provided for @paperPreset.
  ///
  /// In en, this message translates to:
  /// **'Paper'**
  String get paperPreset;

  /// No description provided for @paperLandscape.
  ///
  /// In en, this message translates to:
  /// **'Landscape'**
  String get paperLandscape;

  /// No description provided for @paperBackground.
  ///
  /// In en, this message translates to:
  /// **'Background'**
  String get paperBackground;

  /// No description provided for @bgBlank.
  ///
  /// In en, this message translates to:
  /// **'Blank'**
  String get bgBlank;

  /// No description provided for @bgRuled.
  ///
  /// In en, this message translates to:
  /// **'Ruled'**
  String get bgRuled;

  /// No description provided for @bgGrid.
  ///
  /// In en, this message translates to:
  /// **'Grid'**
  String get bgGrid;

  /// No description provided for @bgDotted.
  ///
  /// In en, this message translates to:
  /// **'Dotted'**
  String get bgDotted;

  /// No description provided for @titleLabel.
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get titleLabel;

  /// No description provided for @newPagedTitle.
  ///
  /// In en, this message translates to:
  /// **'New paged note'**
  String get newPagedTitle;

  /// No description provided for @newInfiniteTitle.
  ///
  /// In en, this message translates to:
  /// **'New infinite canvas'**
  String get newInfiniteTitle;

  /// No description provided for @documentTitleDefaultPaged.
  ///
  /// In en, this message translates to:
  /// **'Untitled note'**
  String get documentTitleDefaultPaged;

  /// No description provided for @documentTitleDefaultInfinite.
  ///
  /// In en, this message translates to:
  /// **'Untitled canvas'**
  String get documentTitleDefaultInfinite;

  /// No description provided for @renameDocument.
  ///
  /// In en, this message translates to:
  /// **'Rename document'**
  String get renameDocument;

  /// No description provided for @settingsLanguage.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get settingsLanguage;

  /// No description provided for @languageSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get languageSystem;

  /// No description provided for @languageChinese.
  ///
  /// In en, this message translates to:
  /// **'简体中文'**
  String get languageChinese;

  /// No description provided for @languageEnglish.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get languageEnglish;

  /// No description provided for @settingsTheme.
  ///
  /// In en, this message translates to:
  /// **'Theme'**
  String get settingsTheme;

  /// No description provided for @themeSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get themeSystem;

  /// No description provided for @themeLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get themeLight;

  /// No description provided for @themeDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get themeDark;

  /// No description provided for @settingsStorage.
  ///
  /// In en, this message translates to:
  /// **'Library location'**
  String get settingsStorage;

  /// No description provided for @settingsVersion.
  ///
  /// In en, this message translates to:
  /// **'Version'**
  String get settingsVersion;

  /// No description provided for @readOnlyBanner.
  ///
  /// In en, this message translates to:
  /// **'Opened read-only in another window'**
  String get readOnlyBanner;

  /// No description provided for @legacyBackupNotice.
  ///
  /// In en, this message translates to:
  /// **'A legacy library was archived to {path} and a fresh library was created.'**
  String legacyBackupNotice(Object path);

  /// No description provided for @backToLibrary.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get backToLibrary;

  /// No description provided for @saveSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved'**
  String get saveSaved;

  /// No description provided for @saveSaving.
  ///
  /// In en, this message translates to:
  /// **'Saving…'**
  String get saveSaving;

  /// No description provided for @saveFailed.
  ///
  /// In en, this message translates to:
  /// **'Save failed'**
  String get saveFailed;

  /// No description provided for @saveFailedBody.
  ///
  /// In en, this message translates to:
  /// **'Changes are kept in memory. Retry saving before closing.'**
  String get saveFailedBody;

  /// No description provided for @undo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get undo;

  /// No description provided for @redo.
  ///
  /// In en, this message translates to:
  /// **'Redo'**
  String get redo;

  /// No description provided for @exportMeowo.
  ///
  /// In en, this message translates to:
  /// **'Export .meowo copy'**
  String get exportMeowo;

  /// No description provided for @exportPng.
  ///
  /// In en, this message translates to:
  /// **'Export current page as PNG'**
  String get exportPng;

  /// No description provided for @exportPdf.
  ///
  /// In en, this message translates to:
  /// **'Export PDF'**
  String get exportPdf;

  /// No description provided for @attachments.
  ///
  /// In en, this message translates to:
  /// **'Attachments'**
  String get attachments;

  /// No description provided for @pressureCurve.
  ///
  /// In en, this message translates to:
  /// **'Pressure curve'**
  String get pressureCurve;

  /// No description provided for @layers.
  ///
  /// In en, this message translates to:
  /// **'Layers'**
  String get layers;

  /// No description provided for @toolPen.
  ///
  /// In en, this message translates to:
  /// **'Pen'**
  String get toolPen;

  /// No description provided for @toolHighlighter.
  ///
  /// In en, this message translates to:
  /// **'Highlighter'**
  String get toolHighlighter;

  /// No description provided for @toolEraser.
  ///
  /// In en, this message translates to:
  /// **'Eraser'**
  String get toolEraser;

  /// No description provided for @toolSelect.
  ///
  /// In en, this message translates to:
  /// **'Select'**
  String get toolSelect;

  /// No description provided for @toolHand.
  ///
  /// In en, this message translates to:
  /// **'Hand'**
  String get toolHand;

  /// No description provided for @penColor.
  ///
  /// In en, this message translates to:
  /// **'Ink color'**
  String get penColor;

  /// No description provided for @strokeWidth.
  ///
  /// In en, this message translates to:
  /// **'Stroke width'**
  String get strokeWidth;

  /// No description provided for @brushPresets.
  ///
  /// In en, this message translates to:
  /// **'Brush presets'**
  String get brushPresets;

  /// No description provided for @brushPresetFine.
  ///
  /// In en, this message translates to:
  /// **'Fine'**
  String get brushPresetFine;

  /// No description provided for @brushPresetStandard.
  ///
  /// In en, this message translates to:
  /// **'Standard'**
  String get brushPresetStandard;

  /// No description provided for @brushPresetBold.
  ///
  /// In en, this message translates to:
  /// **'Bold'**
  String get brushPresetBold;

  /// No description provided for @brushPresetHighlighter.
  ///
  /// In en, this message translates to:
  /// **'Highlighter'**
  String get brushPresetHighlighter;

  /// No description provided for @recentColors.
  ///
  /// In en, this message translates to:
  /// **'Recent colors'**
  String get recentColors;

  /// No description provided for @eraserPixel.
  ///
  /// In en, this message translates to:
  /// **'Pixel eraser'**
  String get eraserPixel;

  /// No description provided for @eraserStroke.
  ///
  /// In en, this message translates to:
  /// **'Whole stroke'**
  String get eraserStroke;

  /// No description provided for @eraserScopeLayer.
  ///
  /// In en, this message translates to:
  /// **'Current layer'**
  String get eraserScopeLayer;

  /// No description provided for @eraserScopeAll.
  ///
  /// In en, this message translates to:
  /// **'Visible layers'**
  String get eraserScopeAll;

  /// No description provided for @insertMenu.
  ///
  /// In en, this message translates to:
  /// **'Insert'**
  String get insertMenu;

  /// No description provided for @insertText.
  ///
  /// In en, this message translates to:
  /// **'Text box'**
  String get insertText;

  /// No description provided for @insertImage.
  ///
  /// In en, this message translates to:
  /// **'Image'**
  String get insertImage;

  /// No description provided for @insertAttachment.
  ///
  /// In en, this message translates to:
  /// **'Attachment'**
  String get insertAttachment;

  /// No description provided for @selectRect.
  ///
  /// In en, this message translates to:
  /// **'Rectangle select'**
  String get selectRect;

  /// No description provided for @selectLasso.
  ///
  /// In en, this message translates to:
  /// **'Freeform select'**
  String get selectLasso;

  /// No description provided for @edit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get edit;

  /// No description provided for @copy.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get copy;

  /// No description provided for @paste.
  ///
  /// In en, this message translates to:
  /// **'Paste'**
  String get paste;

  /// No description provided for @attachmentOpen.
  ///
  /// In en, this message translates to:
  /// **'Open with system app'**
  String get attachmentOpen;

  /// No description provided for @attachmentOpenUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Opening attachments in another app is not supported on this platform yet.'**
  String get attachmentOpenUnsupported;

  /// No description provided for @attachmentsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No attachments'**
  String get attachmentsEmpty;

  /// No description provided for @attachmentsEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'Add any file to keep it inside this document.'**
  String get attachmentsEmptyBody;

  /// No description provided for @attachmentAdd.
  ///
  /// In en, this message translates to:
  /// **'Add attachment'**
  String get attachmentAdd;

  /// No description provided for @attachmentReferenced.
  ///
  /// In en, this message translates to:
  /// **'In use'**
  String get attachmentReferenced;

  /// No description provided for @attachmentUnreferenced.
  ///
  /// In en, this message translates to:
  /// **'Unused'**
  String get attachmentUnreferenced;

  /// No description provided for @attachmentRefPage.
  ///
  /// In en, this message translates to:
  /// **'Page {page}'**
  String attachmentRefPage(Object page);

  /// No description provided for @attachmentDeleteBlocked.
  ///
  /// In en, this message translates to:
  /// **'This attachment is still used on the canvas or in text.'**
  String get attachmentDeleteBlocked;

  /// No description provided for @layerDefault.
  ///
  /// In en, this message translates to:
  /// **'Layer {n}'**
  String layerDefault(Object n);

  /// No description provided for @layerAdd.
  ///
  /// In en, this message translates to:
  /// **'Add layer'**
  String get layerAdd;

  /// No description provided for @layerDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete layer'**
  String get layerDelete;

  /// No description provided for @layerRename.
  ///
  /// In en, this message translates to:
  /// **'Rename layer'**
  String get layerRename;

  /// No description provided for @layerNameHint.
  ///
  /// In en, this message translates to:
  /// **'Layer name'**
  String get layerNameHint;

  /// No description provided for @layerMoveUp.
  ///
  /// In en, this message translates to:
  /// **'Move layer up'**
  String get layerMoveUp;

  /// No description provided for @layerMoveDown.
  ///
  /// In en, this message translates to:
  /// **'Move layer down'**
  String get layerMoveDown;

  /// No description provided for @layerOpacity.
  ///
  /// In en, this message translates to:
  /// **'Opacity'**
  String get layerOpacity;

  /// No description provided for @layerLimit.
  ///
  /// In en, this message translates to:
  /// **'A page can have at most 5 layers.'**
  String get layerLimit;

  /// No description provided for @layerMinimum.
  ///
  /// In en, this message translates to:
  /// **'A page needs at least one layer.'**
  String get layerMinimum;

  /// No description provided for @activeLayerLocked.
  ///
  /// In en, this message translates to:
  /// **'The active layer is locked.'**
  String get activeLayerLocked;

  /// No description provided for @activeLayerHidden.
  ///
  /// In en, this message translates to:
  /// **'The active layer is hidden.'**
  String get activeLayerHidden;

  /// No description provided for @pageIndicator.
  ///
  /// In en, this message translates to:
  /// **'Page {current} of {total}'**
  String pageIndicator(Object current, Object total);

  /// No description provided for @previousPage.
  ///
  /// In en, this message translates to:
  /// **'Previous page'**
  String get previousPage;

  /// No description provided for @nextPage.
  ///
  /// In en, this message translates to:
  /// **'Next page'**
  String get nextPage;

  /// No description provided for @pageOverview.
  ///
  /// In en, this message translates to:
  /// **'Pages'**
  String get pageOverview;

  /// No description provided for @addPage.
  ///
  /// In en, this message translates to:
  /// **'Insert page'**
  String get addPage;

  /// No description provided for @duplicatePage.
  ///
  /// In en, this message translates to:
  /// **'Duplicate page'**
  String get duplicatePage;

  /// No description provided for @deletePage.
  ///
  /// In en, this message translates to:
  /// **'Delete page'**
  String get deletePage;

  /// No description provided for @deletePageBody.
  ///
  /// In en, this message translates to:
  /// **'Delete this page and its contents?'**
  String get deletePageBody;

  /// No description provided for @pageMinimum.
  ///
  /// In en, this message translates to:
  /// **'A document needs at least one page.'**
  String get pageMinimum;

  /// No description provided for @pageLimit.
  ///
  /// In en, this message translates to:
  /// **'A paged document can have at most 500 pages.'**
  String get pageLimit;

  /// No description provided for @bookSourceImmutable.
  ///
  /// In en, this message translates to:
  /// **'Source pages are read-only for structure: you can annotate on them, but cannot edit, delete, or reorder source pages.'**
  String get bookSourceImmutable;

  /// No description provided for @notePageLabel.
  ///
  /// In en, this message translates to:
  /// **'Note'**
  String get notePageLabel;

  /// No description provided for @sourcePageLabel.
  ///
  /// In en, this message translates to:
  /// **'Source'**
  String get sourcePageLabel;

  /// No description provided for @bookSourceHint.
  ///
  /// In en, this message translates to:
  /// **'Source page content and structure are read-only. You can annotate directly on source pages (ink, highlights, elements); insert note pages to edit page text.'**
  String get bookSourceHint;

  /// No description provided for @fitContent.
  ///
  /// In en, this message translates to:
  /// **'Fit content'**
  String get fitContent;

  /// No description provided for @fitTextBox.
  ///
  /// In en, this message translates to:
  /// **'Fit text box'**
  String get fitTextBox;

  /// No description provided for @fitPage.
  ///
  /// In en, this message translates to:
  /// **'Fit page'**
  String get fitPage;

  /// No description provided for @zoom.
  ///
  /// In en, this message translates to:
  /// **'Zoom'**
  String get zoom;

  /// No description provided for @emptyCanvasNotice.
  ///
  /// In en, this message translates to:
  /// **'Nothing to fit yet'**
  String get emptyCanvasNotice;

  /// No description provided for @textEditorAddTitle.
  ///
  /// In en, this message translates to:
  /// **'Insert text box'**
  String get textEditorAddTitle;

  /// No description provided for @textEditorEditTitle.
  ///
  /// In en, this message translates to:
  /// **'Edit text'**
  String get textEditorEditTitle;

  /// No description provided for @markdownSource.
  ///
  /// In en, this message translates to:
  /// **'Markdown'**
  String get markdownSource;

  /// No description provided for @markdownPreview.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get markdownPreview;

  /// No description provided for @markdownHint.
  ///
  /// In en, this message translates to:
  /// **'Write Markdown…'**
  String get markdownHint;

  /// No description provided for @imageEditTitle.
  ///
  /// In en, this message translates to:
  /// **'Edit image'**
  String get imageEditTitle;

  /// No description provided for @cropLeft.
  ///
  /// In en, this message translates to:
  /// **'Left'**
  String get cropLeft;

  /// No description provided for @cropRight.
  ///
  /// In en, this message translates to:
  /// **'Right'**
  String get cropRight;

  /// No description provided for @cropTop.
  ///
  /// In en, this message translates to:
  /// **'Top'**
  String get cropTop;

  /// No description provided for @cropBottom.
  ///
  /// In en, this message translates to:
  /// **'Bottom'**
  String get cropBottom;

  /// No description provided for @rotateLeft.
  ///
  /// In en, this message translates to:
  /// **'Rotate left'**
  String get rotateLeft;

  /// No description provided for @rotateRight.
  ///
  /// In en, this message translates to:
  /// **'Rotate right'**
  String get rotateRight;

  /// No description provided for @flipHorizontal.
  ///
  /// In en, this message translates to:
  /// **'Flip horizontally'**
  String get flipHorizontal;

  /// No description provided for @flipVertical.
  ///
  /// In en, this message translates to:
  /// **'Flip vertically'**
  String get flipVertical;

  /// No description provided for @imageUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Image unavailable'**
  String get imageUnavailable;

  /// No description provided for @pressureCurveTitlePen.
  ///
  /// In en, this message translates to:
  /// **'Pen pressure curve'**
  String get pressureCurveTitlePen;

  /// No description provided for @pressureCurveTitleHighlighter.
  ///
  /// In en, this message translates to:
  /// **'Highlighter pressure curve'**
  String get pressureCurveTitleHighlighter;

  /// No description provided for @pressureCurveBody.
  ///
  /// In en, this message translates to:
  /// **'Drag control points to shape how pressure affects stroke width.'**
  String get pressureCurveBody;

  /// No description provided for @exportPdfTitle.
  ///
  /// In en, this message translates to:
  /// **'Export PDF'**
  String get exportPdfTitle;

  /// No description provided for @exportPdfRangeBody.
  ///
  /// In en, this message translates to:
  /// **'Choose which pages to export. Page numbers follow the current document order.'**
  String get exportPdfRangeBody;

  /// No description provided for @exportAllPages.
  ///
  /// In en, this message translates to:
  /// **'All pages ({n})'**
  String exportAllPages(Object n);

  /// No description provided for @exportCurrentPage.
  ///
  /// In en, this message translates to:
  /// **'Current page ({n})'**
  String exportCurrentPage(Object n);

  /// No description provided for @exportCustomRange.
  ///
  /// In en, this message translates to:
  /// **'Custom range'**
  String get exportCustomRange;

  /// No description provided for @exportRangeHint.
  ///
  /// In en, this message translates to:
  /// **'e.g. 1-3, 5, 8-9'**
  String get exportRangeHint;

  /// No description provided for @exportRangeEmpty.
  ///
  /// In en, this message translates to:
  /// **'Enter a page range.'**
  String get exportRangeEmpty;

  /// No description provided for @exportRangeToken.
  ///
  /// In en, this message translates to:
  /// **'Unrecognized page range: {token}'**
  String exportRangeToken(Object token);

  /// No description provided for @exportRangeStartEnd.
  ///
  /// In en, this message translates to:
  /// **'Range start is greater than end: {token}'**
  String exportRangeStartEnd(Object token);

  /// No description provided for @exportRangeOutOfBounds.
  ///
  /// In en, this message translates to:
  /// **'Page {page} is out of range (1–{total}).'**
  String exportRangeOutOfBounds(Object page, Object total);

  /// No description provided for @exportRangeStartAtOne.
  ///
  /// In en, this message translates to:
  /// **'Pages start at 1.'**
  String get exportRangeStartAtOne;

  /// No description provided for @exportRangeEmptyItem.
  ///
  /// In en, this message translates to:
  /// **'Page range contains an empty item.'**
  String get exportRangeEmptyItem;

  /// No description provided for @exportRangeNoPages.
  ///
  /// In en, this message translates to:
  /// **'No pages selected.'**
  String get exportRangeNoPages;

  /// No description provided for @exportRangeNoExportPages.
  ///
  /// In en, this message translates to:
  /// **'This document has no pages to export.'**
  String get exportRangeNoExportPages;

  /// No description provided for @exportButton.
  ///
  /// In en, this message translates to:
  /// **'Export'**
  String get exportButton;

  /// No description provided for @exportOverwriteTitle.
  ///
  /// In en, this message translates to:
  /// **'File already exists'**
  String get exportOverwriteTitle;

  /// No description provided for @exportOverwriteBody.
  ///
  /// In en, this message translates to:
  /// **'A file already exists at:\n{path}\n\nReplace it?'**
  String exportOverwriteBody(Object path);

  /// No description provided for @replace.
  ///
  /// In en, this message translates to:
  /// **'Replace'**
  String get replace;

  /// No description provided for @exportPdfProgressTitle.
  ///
  /// In en, this message translates to:
  /// **'Exporting PDF'**
  String get exportPdfProgressTitle;

  /// No description provided for @exportPdfPhasePreparing.
  ///
  /// In en, this message translates to:
  /// **'Rendering text, images and attachment icons…'**
  String get exportPdfPhasePreparing;

  /// No description provided for @exportPdfPhaseExporting.
  ///
  /// In en, this message translates to:
  /// **'Writing vector pages…'**
  String get exportPdfPhaseExporting;

  /// No description provided for @exportPdfPhaseSaving.
  ///
  /// In en, this message translates to:
  /// **'Saving PDF…'**
  String get exportPdfPhaseSaving;

  /// No description provided for @exportPdfPhaseCancelling.
  ///
  /// In en, this message translates to:
  /// **'Cancelling…'**
  String get exportPdfPhaseCancelling;

  /// No description provided for @exportPdfPhaseDone.
  ///
  /// In en, this message translates to:
  /// **'Finishing…'**
  String get exportPdfPhaseDone;

  /// No description provided for @exportCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get exportCancel;

  /// No description provided for @exportCancelling.
  ///
  /// In en, this message translates to:
  /// **'Cancelling…'**
  String get exportCancelling;

  /// No description provided for @exportCancelled.
  ///
  /// In en, this message translates to:
  /// **'Export cancelled'**
  String get exportCancelled;

  /// No description provided for @exportPagesProgress.
  ///
  /// In en, this message translates to:
  /// **'{completed} / {total} pages'**
  String exportPagesProgress(Object completed, Object total);

  /// No description provided for @exportPdfSuccessTitle.
  ///
  /// In en, this message translates to:
  /// **'PDF exported'**
  String get exportPdfSuccessTitle;

  /// No description provided for @exportSavedAt.
  ///
  /// In en, this message translates to:
  /// **'Saved to'**
  String get exportSavedAt;

  /// No description provided for @exportedPagesRange.
  ///
  /// In en, this message translates to:
  /// **'Exported pages: {ranges}'**
  String exportedPagesRange(Object ranges);

  /// No description provided for @exportFallbackTitle.
  ///
  /// In en, this message translates to:
  /// **'PNG fallback pages ({count})'**
  String exportFallbackTitle(Object count);

  /// No description provided for @exportFallbackPage.
  ///
  /// In en, this message translates to:
  /// **'Page {page} · {reason}'**
  String exportFallbackPage(Object page, Object reason);

  /// No description provided for @exportWarningsTitle.
  ///
  /// In en, this message translates to:
  /// **'Warnings ({count})'**
  String exportWarningsTitle(Object count);

  /// No description provided for @pdfExportEstimateTitle.
  ///
  /// In en, this message translates to:
  /// **'Export may take a while'**
  String get pdfExportEstimateTitle;

  /// No description provided for @pdfExportEstimateBody.
  ///
  /// In en, this message translates to:
  /// **'Estimated size {size}, estimated time {time}.\n\nThis is only an estimate; you can continue.'**
  String pdfExportEstimateBody(Object size, Object time);

  /// No description provided for @pdfExportContinue.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get pdfExportContinue;

  /// No description provided for @durationSeconds.
  ///
  /// In en, this message translates to:
  /// **'{seconds} s'**
  String durationSeconds(Object seconds);

  /// No description provided for @durationMinutes.
  ///
  /// In en, this message translates to:
  /// **'{minutes} min'**
  String durationMinutes(Object minutes);

  /// No description provided for @fallbackMissingSource.
  ///
  /// In en, this message translates to:
  /// **'Original PDF is unavailable'**
  String get fallbackMissingSource;

  /// No description provided for @fallbackEpub.
  ///
  /// In en, this message translates to:
  /// **'EPUB fixed pages use PNG snapshots'**
  String get fallbackEpub;

  /// No description provided for @fallbackEncrypted.
  ///
  /// In en, this message translates to:
  /// **'Encrypted PDF pages use PNG snapshots'**
  String get fallbackEncrypted;

  /// No description provided for @fallbackNotPdf.
  ///
  /// In en, this message translates to:
  /// **'Book source is not a PDF'**
  String get fallbackNotPdf;

  /// No description provided for @fallbackPageOutOfRange.
  ///
  /// In en, this message translates to:
  /// **'Source page index is out of range'**
  String get fallbackPageOutOfRange;

  /// No description provided for @fallbackMissingIndex.
  ///
  /// In en, this message translates to:
  /// **'Source page index is missing'**
  String get fallbackMissingIndex;

  /// No description provided for @fallbackLargeSource.
  ///
  /// In en, this message translates to:
  /// **'PDF is larger than 128 MiB and uses PNG pages'**
  String get fallbackLargeSource;

  /// No description provided for @fallbackStreamFailed.
  ///
  /// In en, this message translates to:
  /// **'Original PDF could not be read'**
  String get fallbackStreamFailed;

  /// No description provided for @fallbackVectorFailed.
  ///
  /// In en, this message translates to:
  /// **'Vector rendering failed'**
  String get fallbackVectorFailed;

  /// No description provided for @fallbackMissingBitmap.
  ///
  /// In en, this message translates to:
  /// **'PNG page snapshot is missing'**
  String get fallbackMissingBitmap;

  /// No description provided for @fallbackUnknown.
  ///
  /// In en, this message translates to:
  /// **'Unknown reason'**
  String get fallbackUnknown;

  /// No description provided for @exportPngInfinite.
  ///
  /// In en, this message translates to:
  /// **'PNG exported (cropped to content)'**
  String get exportPngInfinite;

  /// No description provided for @exportPngPage.
  ///
  /// In en, this message translates to:
  /// **'PNG exported'**
  String get exportPngPage;

  /// No description provided for @exportMeowoSuccess.
  ///
  /// In en, this message translates to:
  /// **'Exported to {path}'**
  String exportMeowoSuccess(Object path);

  /// No description provided for @exportPdfFailed.
  ///
  /// In en, this message translates to:
  /// **'PDF export failed: {error}'**
  String exportPdfFailed(Object error);

  /// No description provided for @openAttachmentFailed.
  ///
  /// In en, this message translates to:
  /// **'Unable to open attachment: {error}'**
  String openAttachmentFailed(Object error);

  /// No description provided for @operationFailed.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong: {error}'**
  String operationFailed(Object error);

  /// No description provided for @errorWorkspaceReadOnly.
  ///
  /// In en, this message translates to:
  /// **'The library is open read-only in another window.'**
  String get errorWorkspaceReadOnly;

  /// No description provided for @errorBookPasswordRequired.
  ///
  /// In en, this message translates to:
  /// **'This book is password-protected. Enter its password to import.'**
  String get errorBookPasswordRequired;

  /// No description provided for @errorBookPasswordInvalid.
  ///
  /// In en, this message translates to:
  /// **'Incorrect password.'**
  String get errorBookPasswordInvalid;

  /// No description provided for @errorAssetTooLarge.
  ///
  /// In en, this message translates to:
  /// **'This file is larger than the 512 MiB attachment limit.'**
  String get errorAssetTooLarge;

  /// No description provided for @errorAssetInUse.
  ///
  /// In en, this message translates to:
  /// **'This asset is still referenced.'**
  String get errorAssetInUse;

  /// No description provided for @errorAssetProtected.
  ///
  /// In en, this message translates to:
  /// **'Book internals cannot be deleted.'**
  String get errorAssetProtected;

  /// No description provided for @errorTargetExists.
  ///
  /// In en, this message translates to:
  /// **'A file with that name already exists.'**
  String get errorTargetExists;

  /// No description provided for @errorWorkspaceFormatUnsupported.
  ///
  /// In en, this message translates to:
  /// **'This library uses an old or unsupported format.'**
  String get errorWorkspaceFormatUnsupported;

  /// No description provided for @errorBookOpenFailed.
  ///
  /// In en, this message translates to:
  /// **'Unable to open this book.'**
  String get errorBookOpenFailed;

  /// No description provided for @errorImportFailed.
  ///
  /// In en, this message translates to:
  /// **'Unable to import this file.'**
  String get errorImportFailed;

  /// No description provided for @errorVectorUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Vector pages are not available.'**
  String get errorVectorUnavailable;

  /// No description provided for @errorDocumentNotFound.
  ///
  /// In en, this message translates to:
  /// **'Document not found.'**
  String get errorDocumentNotFound;

  /// No description provided for @errorLegacyDocument.
  ///
  /// In en, this message translates to:
  /// **'This document uses an old format.'**
  String get errorLegacyDocument;

  /// No description provided for @errorOutOfMemory.
  ///
  /// In en, this message translates to:
  /// **'The operation ran out of memory.'**
  String get errorOutOfMemory;

  /// No description provided for @errorGeneric.
  ///
  /// In en, this message translates to:
  /// **'Unexpected error.'**
  String get errorGeneric;

  /// No description provided for @libraryTab.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get libraryTab;

  /// No description provided for @closeTab.
  ///
  /// In en, this message translates to:
  /// **'Close tab'**
  String get closeTab;

  /// No description provided for @pagePickerTitle.
  ///
  /// In en, this message translates to:
  /// **'Pages'**
  String get pagePickerTitle;

  /// No description provided for @addNotePage.
  ///
  /// In en, this message translates to:
  /// **'Insert note page'**
  String get addNotePage;

  /// No description provided for @readOnlySessionBody.
  ///
  /// In en, this message translates to:
  /// **'Another Meowo window is using this library. You can browse and export, but editing is disabled.'**
  String get readOnlySessionBody;

  /// No description provided for @pageTextOverflowHint.
  ///
  /// In en, this message translates to:
  /// **'Text overflows this box'**
  String get pageTextOverflowHint;

  /// No description provided for @errorFileNotFound.
  ///
  /// In en, this message translates to:
  /// **'File not found.'**
  String get errorFileNotFound;

  /// No description provided for @errorStorage.
  ///
  /// In en, this message translates to:
  /// **'Storage operation failed.'**
  String get errorStorage;

  /// No description provided for @errorInvalidRequest.
  ///
  /// In en, this message translates to:
  /// **'The request is invalid.'**
  String get errorInvalidRequest;

  /// No description provided for @errorPageLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Unable to load this page.'**
  String get errorPageLoadFailed;

  /// No description provided for @errorFolderNotFound.
  ///
  /// In en, this message translates to:
  /// **'Folder not found.'**
  String get errorFolderNotFound;

  /// No description provided for @errorTargetDirectoryMissing.
  ///
  /// In en, this message translates to:
  /// **'The destination folder does not exist.'**
  String get errorTargetDirectoryMissing;

  /// No description provided for @errorWorkspaceUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The library is not available.'**
  String get errorWorkspaceUnavailable;

  /// No description provided for @errorAssetNotFound.
  ///
  /// In en, this message translates to:
  /// **'Attachment not found.'**
  String get errorAssetNotFound;

  /// No description provided for @errorImportInProgress.
  ///
  /// In en, this message translates to:
  /// **'Another import is already running.'**
  String get errorImportInProgress;

  /// No description provided for @errorPdfExportFailed.
  ///
  /// In en, this message translates to:
  /// **'PDF export failed.'**
  String get errorPdfExportFailed;

  /// No description provided for @layerHide.
  ///
  /// In en, this message translates to:
  /// **'Hide layer'**
  String get layerHide;

  /// No description provided for @layerShow.
  ///
  /// In en, this message translates to:
  /// **'Show layer'**
  String get layerShow;

  /// No description provided for @layerLock.
  ///
  /// In en, this message translates to:
  /// **'Lock layer'**
  String get layerLock;

  /// No description provided for @layerUnlock.
  ///
  /// In en, this message translates to:
  /// **'Unlock layer'**
  String get layerUnlock;

  /// No description provided for @colorBlack.
  ///
  /// In en, this message translates to:
  /// **'Black'**
  String get colorBlack;

  /// No description provided for @colorRed.
  ///
  /// In en, this message translates to:
  /// **'Red'**
  String get colorRed;

  /// No description provided for @colorOrange.
  ///
  /// In en, this message translates to:
  /// **'Orange'**
  String get colorOrange;

  /// No description provided for @colorGreen.
  ///
  /// In en, this message translates to:
  /// **'Green'**
  String get colorGreen;

  /// No description provided for @colorBlue.
  ///
  /// In en, this message translates to:
  /// **'Blue'**
  String get colorBlue;

  /// No description provided for @colorPurple.
  ///
  /// In en, this message translates to:
  /// **'Purple'**
  String get colorPurple;

  /// No description provided for @colorYellow.
  ///
  /// In en, this message translates to:
  /// **'Yellow'**
  String get colorYellow;

  /// No description provided for @colorGray.
  ///
  /// In en, this message translates to:
  /// **'Gray'**
  String get colorGray;

  /// No description provided for @colorCoral.
  ///
  /// In en, this message translates to:
  /// **'Coral'**
  String get colorCoral;

  /// No description provided for @colorCyan.
  ///
  /// In en, this message translates to:
  /// **'Cyan'**
  String get colorCyan;

  /// No description provided for @colorMint.
  ///
  /// In en, this message translates to:
  /// **'Mint'**
  String get colorMint;

  /// No description provided for @colorLavender.
  ///
  /// In en, this message translates to:
  /// **'Lavender'**
  String get colorLavender;

  /// No description provided for @colorPeach.
  ///
  /// In en, this message translates to:
  /// **'Peach'**
  String get colorPeach;

  /// No description provided for @titleRequired.
  ///
  /// In en, this message translates to:
  /// **'Title cannot be empty.'**
  String get titleRequired;

  /// No description provided for @folderNameRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter a folder name.'**
  String get folderNameRequired;

  /// No description provided for @exportWarningMissingOverlay.
  ///
  /// In en, this message translates to:
  /// **'Page {page} has no rendered overlay image'**
  String exportWarningMissingOverlay(Object page);

  /// No description provided for @exportWarningOverlayEmbedFailed.
  ///
  /// In en, this message translates to:
  /// **'Page {page}: text/image overlay could not be embedded ({detail})'**
  String exportWarningOverlayEmbedFailed(Object detail, Object page);

  /// No description provided for @exportWarningBitmapEmbedFailed.
  ///
  /// In en, this message translates to:
  /// **'Page {page}: PNG fallback image could not be embedded ({detail})'**
  String exportWarningBitmapEmbedFailed(Object detail, Object page);

  /// No description provided for @exportWarningMissingBitmap.
  ///
  /// In en, this message translates to:
  /// **'Page {page} is missing its PNG fallback image'**
  String exportWarningMissingBitmap(Object page);

  /// No description provided for @canvasLabel.
  ///
  /// In en, this message translates to:
  /// **'Drawing canvas'**
  String get canvasLabel;

  /// No description provided for @oneDocument.
  ///
  /// In en, this message translates to:
  /// **'1 document'**
  String get oneDocument;

  /// No description provided for @oneMemo.
  ///
  /// In en, this message translates to:
  /// **'1 memo'**
  String get oneMemo;

  /// No description provided for @oneTodo.
  ///
  /// In en, this message translates to:
  /// **'1 task'**
  String get oneTodo;

  /// No description provided for @onePage.
  ///
  /// In en, this message translates to:
  /// **'1 page'**
  String get onePage;

  /// No description provided for @errorFilePickFailed.
  ///
  /// In en, this message translates to:
  /// **'Unable to pick a file.'**
  String get errorFilePickFailed;

  /// No description provided for @errorSafBusy.
  ///
  /// In en, this message translates to:
  /// **'Another save dialog is already open. Finish or cancel it first.'**
  String get errorSafBusy;

  /// No description provided for @errorExportCreateFailed.
  ///
  /// In en, this message translates to:
  /// **'Unable to create the export file.'**
  String get errorExportCreateFailed;

  /// No description provided for @errorExportCopyFailed.
  ///
  /// In en, this message translates to:
  /// **'Unable to copy the exported file to the chosen location.'**
  String get errorExportCopyFailed;

  /// No description provided for @errorExportCopyCancelled.
  ///
  /// In en, this message translates to:
  /// **'Export was cancelled while copying.'**
  String get errorExportCopyCancelled;

  /// No description provided for @toolTextSelect.
  ///
  /// In en, this message translates to:
  /// **'Text select'**
  String get toolTextSelect;

  /// No description provided for @sortRecentlyOpened.
  ///
  /// In en, this message translates to:
  /// **'Recently opened'**
  String get sortRecentlyOpened;

  /// No description provided for @readingProgressFormat.
  ///
  /// In en, this message translates to:
  /// **'Page {page} of {total}'**
  String readingProgressFormat(Object page, Object total);

  /// No description provided for @continueReading.
  ///
  /// In en, this message translates to:
  /// **'Continue reading'**
  String get continueReading;

  /// No description provided for @errorSourceOpenFailed.
  ///
  /// In en, this message translates to:
  /// **'Unable to open the original book source.'**
  String get errorSourceOpenFailed;

  /// No description provided for @errorSourceUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The original book source is unavailable.'**
  String get errorSourceUnavailable;

  /// No description provided for @errorBookmarkLimitReached.
  ///
  /// In en, this message translates to:
  /// **'You can add up to 40 bookmarks.'**
  String get errorBookmarkLimitReached;

  /// No description provided for @errorInvalidBookmarkLabel.
  ///
  /// In en, this message translates to:
  /// **'Bookmark label must be at most 40 characters and 120 bytes.'**
  String get errorInvalidBookmarkLabel;

  /// No description provided for @errorBookmarkNotFound.
  ///
  /// In en, this message translates to:
  /// **'Bookmark not found.'**
  String get errorBookmarkNotFound;

  /// No description provided for @errorTextLayerTooLarge.
  ///
  /// In en, this message translates to:
  /// **'This page\'s text layer is too large to display.'**
  String get errorTextLayerTooLarge;

  /// No description provided for @errorPageReaderFailed.
  ///
  /// In en, this message translates to:
  /// **'Unable to read this page\'s text layer.'**
  String get errorPageReaderFailed;

  /// No description provided for @readerSearch.
  ///
  /// In en, this message translates to:
  /// **'Search in book'**
  String get readerSearch;

  /// No description provided for @readerOutline.
  ///
  /// In en, this message translates to:
  /// **'Contents'**
  String get readerOutline;

  /// No description provided for @readerBookmarkAdd.
  ///
  /// In en, this message translates to:
  /// **'Add bookmark'**
  String get readerBookmarkAdd;

  /// No description provided for @readerBookmarkRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove bookmark'**
  String get readerBookmarkRemove;

  /// No description provided for @readerBookmarkAdded.
  ///
  /// In en, this message translates to:
  /// **'Bookmark added'**
  String get readerBookmarkAdded;

  /// No description provided for @readerBookmarkRemoved.
  ///
  /// In en, this message translates to:
  /// **'Bookmark removed'**
  String get readerBookmarkRemoved;

  /// No description provided for @readerBookmarks.
  ///
  /// In en, this message translates to:
  /// **'Bookmarks'**
  String get readerBookmarks;

  /// No description provided for @readerPageText.
  ///
  /// In en, this message translates to:
  /// **'Page text'**
  String get readerPageText;

  /// No description provided for @readerAnnotate.
  ///
  /// In en, this message translates to:
  /// **'Annotate'**
  String get readerAnnotate;

  /// No description provided for @readerTools.
  ///
  /// In en, this message translates to:
  /// **'Tools'**
  String get readerTools;

  /// No description provided for @readingMode.
  ///
  /// In en, this message translates to:
  /// **'Reading mode'**
  String get readingMode;

  /// No description provided for @readerSelectText.
  ///
  /// In en, this message translates to:
  /// **'Select text'**
  String get readerSelectText;

  /// No description provided for @readerHand.
  ///
  /// In en, this message translates to:
  /// **'Swipe pages'**
  String get readerHand;

  /// No description provided for @readerLayoutScroll.
  ///
  /// In en, this message translates to:
  /// **'Continuous scroll'**
  String get readerLayoutScroll;

  /// No description provided for @readerLayoutPaged.
  ///
  /// In en, this message translates to:
  /// **'Paged view'**
  String get readerLayoutPaged;

  /// No description provided for @searchInBookTitle.
  ///
  /// In en, this message translates to:
  /// **'Search in book'**
  String get searchInBookTitle;

  /// No description provided for @searchFieldHint.
  ///
  /// In en, this message translates to:
  /// **'Search this book'**
  String get searchFieldHint;

  /// No description provided for @searchPrompt.
  ///
  /// In en, this message translates to:
  /// **'Enter a word or phrase to search this book.'**
  String get searchPrompt;

  /// No description provided for @searchLoading.
  ///
  /// In en, this message translates to:
  /// **'Searching…'**
  String get searchLoading;

  /// No description provided for @searchNoResults.
  ///
  /// In en, this message translates to:
  /// **'No matches found'**
  String get searchNoResults;

  /// No description provided for @searchNoResultsBody.
  ///
  /// In en, this message translates to:
  /// **'Try a different word or phrase.'**
  String get searchNoResultsBody;

  /// No description provided for @searchResultsCount.
  ///
  /// In en, this message translates to:
  /// **'{n} matches'**
  String searchResultsCount(Object n);

  /// No description provided for @searchTruncated.
  ///
  /// In en, this message translates to:
  /// **'Showing the first 200 matches.'**
  String get searchTruncated;

  /// No description provided for @searchTextOnlyNotice.
  ///
  /// In en, this message translates to:
  /// **'Matches use saved page text. Highlights are not available for this book.'**
  String get searchTextOnlyNotice;

  /// No description provided for @searchUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Search is unavailable for this book'**
  String get searchUnavailable;

  /// No description provided for @searchUnavailableBody.
  ///
  /// In en, this message translates to:
  /// **'This book has no extractable text layer, or it uses image pages. OCR is not available.'**
  String get searchUnavailableBody;

  /// No description provided for @searchMatchPosition.
  ///
  /// In en, this message translates to:
  /// **'{current} of {total}'**
  String searchMatchPosition(Object current, Object total);

  /// No description provided for @previousMatch.
  ///
  /// In en, this message translates to:
  /// **'Previous match'**
  String get previousMatch;

  /// No description provided for @nextMatch.
  ///
  /// In en, this message translates to:
  /// **'Next match'**
  String get nextMatch;

  /// No description provided for @searchClear.
  ///
  /// In en, this message translates to:
  /// **'Clear search'**
  String get searchClear;

  /// No description provided for @outlineEmpty.
  ///
  /// In en, this message translates to:
  /// **'No contents available'**
  String get outlineEmpty;

  /// No description provided for @outlineEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'This book does not include a table of contents.'**
  String get outlineEmptyBody;

  /// No description provided for @readerUnavailableTitle.
  ///
  /// In en, this message translates to:
  /// **'Reading tools unavailable'**
  String get readerUnavailableTitle;

  /// No description provided for @readerUnavailableBody.
  ///
  /// In en, this message translates to:
  /// **'This book has no searchable text layer or outline. Image pages and protected books are not OCR-processed.'**
  String get readerUnavailableBody;

  /// No description provided for @pageTextEmpty.
  ///
  /// In en, this message translates to:
  /// **'No extracted text on this page'**
  String get pageTextEmpty;

  /// No description provided for @pageTextEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'The source may be an image or have no text layer. OCR is not available.'**
  String get pageTextEmptyBody;

  /// No description provided for @copyAll.
  ///
  /// In en, this message translates to:
  /// **'Copy all'**
  String get copyAll;

  /// No description provided for @copyBookmarksMarkdown.
  ///
  /// In en, this message translates to:
  /// **'Copy as Markdown'**
  String get copyBookmarksMarkdown;

  /// No description provided for @exportMarkdown.
  ///
  /// In en, this message translates to:
  /// **'Export notes as Markdown'**
  String get exportMarkdown;

  /// No description provided for @copied.
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get copied;

  /// No description provided for @copyFailed.
  ///
  /// In en, this message translates to:
  /// **'Copy failed'**
  String get copyFailed;

  /// No description provided for @externalLinkTitle.
  ///
  /// In en, this message translates to:
  /// **'External link'**
  String get externalLinkTitle;

  /// No description provided for @externalLinkBody.
  ///
  /// In en, this message translates to:
  /// **'This link points outside the book and will not open automatically. Copy the address if you want to open it yourself.'**
  String get externalLinkBody;

  /// No description provided for @bookmarkLabelTitle.
  ///
  /// In en, this message translates to:
  /// **'Bookmark label'**
  String get bookmarkLabelTitle;

  /// No description provided for @bookmarkLabelHint.
  ///
  /// In en, this message translates to:
  /// **'Optional label'**
  String get bookmarkLabelHint;

  /// No description provided for @bookmarksEmpty.
  ///
  /// In en, this message translates to:
  /// **'No bookmarks'**
  String get bookmarksEmpty;

  /// No description provided for @bookmarksEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'Bookmark pages to jump back to them quickly.'**
  String get bookmarksEmptyBody;

  /// No description provided for @bookmarkEditLabel.
  ///
  /// In en, this message translates to:
  /// **'Edit bookmark label'**
  String get bookmarkEditLabel;

  /// No description provided for @jumpToPage.
  ///
  /// In en, this message translates to:
  /// **'Go to page'**
  String get jumpToPage;

  /// No description provided for @jumpToPageHint.
  ///
  /// In en, this message translates to:
  /// **'Page 1–{total}'**
  String jumpToPageHint(Object total);

  /// No description provided for @go.
  ///
  /// In en, this message translates to:
  /// **'Go'**
  String get go;

  /// No description provided for @pageJumpInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a page between 1 and {total}.'**
  String pageJumpInvalid(Object total);

  /// No description provided for @filterAllPages.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get filterAllPages;

  /// No description provided for @filterNotePages.
  ///
  /// In en, this message translates to:
  /// **'Notes'**
  String get filterNotePages;

  /// No description provided for @filterAnnotated.
  ///
  /// In en, this message translates to:
  /// **'Annotated'**
  String get filterAnnotated;

  /// No description provided for @filterBookmarked.
  ///
  /// In en, this message translates to:
  /// **'Bookmarked'**
  String get filterBookmarked;

  /// No description provided for @filterEmptyNotes.
  ///
  /// In en, this message translates to:
  /// **'No note pages'**
  String get filterEmptyNotes;

  /// No description provided for @filterEmptyAnnotated.
  ///
  /// In en, this message translates to:
  /// **'No annotated pages'**
  String get filterEmptyAnnotated;

  /// No description provided for @filterEmptyBookmarked.
  ///
  /// In en, this message translates to:
  /// **'No bookmarked pages'**
  String get filterEmptyBookmarked;

  /// No description provided for @annotationsCount.
  ///
  /// In en, this message translates to:
  /// **'{n} annotations'**
  String annotationsCount(Object n);

  /// Semantics label for a page tile.
  ///
  /// In en, this message translates to:
  /// **'Page {page} of {total}, {annotations}'**
  String pageTileSemantic(int page, int total, String annotations);

  /// No description provided for @bookmarkMarker.
  ///
  /// In en, this message translates to:
  /// **'Bookmarked'**
  String get bookmarkMarker;

  /// No description provided for @pageReorderFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not move this page.'**
  String get pageReorderFailed;

  /// No description provided for @pageActions.
  ///
  /// In en, this message translates to:
  /// **'Page actions'**
  String get pageActions;

  /// No description provided for @insertNotePageBody.
  ///
  /// In en, this message translates to:
  /// **'Choose where to add the editable note page.'**
  String get insertNotePageBody;

  /// No description provided for @insertAfterCurrent.
  ///
  /// In en, this message translates to:
  /// **'After current page'**
  String get insertAfterCurrent;

  /// No description provided for @insertAtEnd.
  ///
  /// In en, this message translates to:
  /// **'At end of document'**
  String get insertAtEnd;

  /// No description provided for @insertPageFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not insert the page.'**
  String get insertPageFailed;

  /// No description provided for @moveToEnd.
  ///
  /// In en, this message translates to:
  /// **'Move to end'**
  String get moveToEnd;

  /// No description provided for @readerMenu.
  ///
  /// In en, this message translates to:
  /// **'Reading tools'**
  String get readerMenu;

  /// No description provided for @oneSearchMatch.
  ///
  /// In en, this message translates to:
  /// **'1 match'**
  String get oneSearchMatch;

  /// No description provided for @oneAnnotation.
  ///
  /// In en, this message translates to:
  /// **'1 annotation'**
  String get oneAnnotation;

  /// No description provided for @errorOutlineLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Unable to load the book outline.'**
  String get errorOutlineLoadFailed;

  /// No description provided for @toolShape.
  ///
  /// In en, this message translates to:
  /// **'Shape'**
  String get toolShape;

  /// No description provided for @shapeKind.
  ///
  /// In en, this message translates to:
  /// **'Shape type'**
  String get shapeKind;

  /// No description provided for @shapeLine.
  ///
  /// In en, this message translates to:
  /// **'Line'**
  String get shapeLine;

  /// No description provided for @shapeArrow.
  ///
  /// In en, this message translates to:
  /// **'Arrow'**
  String get shapeArrow;

  /// No description provided for @shapeRectangle.
  ///
  /// In en, this message translates to:
  /// **'Rectangle'**
  String get shapeRectangle;

  /// No description provided for @shapeEllipse.
  ///
  /// In en, this message translates to:
  /// **'Ellipse'**
  String get shapeEllipse;

  /// No description provided for @textStyle.
  ///
  /// In en, this message translates to:
  /// **'Text style'**
  String get textStyle;

  /// No description provided for @fontSize.
  ///
  /// In en, this message translates to:
  /// **'Font size'**
  String get fontSize;

  /// No description provided for @lineHeight.
  ///
  /// In en, this message translates to:
  /// **'Line height'**
  String get lineHeight;

  /// No description provided for @textColor.
  ///
  /// In en, this message translates to:
  /// **'Text color'**
  String get textColor;

  /// No description provided for @textOpacity.
  ///
  /// In en, this message translates to:
  /// **'Text opacity'**
  String get textOpacity;

  /// No description provided for @textAlignLeft.
  ///
  /// In en, this message translates to:
  /// **'Align left'**
  String get textAlignLeft;

  /// No description provided for @textAlignCenter.
  ///
  /// In en, this message translates to:
  /// **'Align center'**
  String get textAlignCenter;

  /// No description provided for @textAlignRight.
  ///
  /// In en, this message translates to:
  /// **'Align right'**
  String get textAlignRight;

  /// No description provided for @additiveSelection.
  ///
  /// In en, this message translates to:
  /// **'Add to selection'**
  String get additiveSelection;

  /// No description provided for @arrangeSelection.
  ///
  /// In en, this message translates to:
  /// **'Arrange'**
  String get arrangeSelection;

  /// No description provided for @alignLeft.
  ///
  /// In en, this message translates to:
  /// **'Align left'**
  String get alignLeft;

  /// No description provided for @alignHorizontalCenter.
  ///
  /// In en, this message translates to:
  /// **'Center horizontally'**
  String get alignHorizontalCenter;

  /// No description provided for @alignRight.
  ///
  /// In en, this message translates to:
  /// **'Align right'**
  String get alignRight;

  /// No description provided for @alignTop.
  ///
  /// In en, this message translates to:
  /// **'Align top'**
  String get alignTop;

  /// No description provided for @alignVerticalCenter.
  ///
  /// In en, this message translates to:
  /// **'Center vertically'**
  String get alignVerticalCenter;

  /// No description provided for @alignBottom.
  ///
  /// In en, this message translates to:
  /// **'Align bottom'**
  String get alignBottom;

  /// No description provided for @distributeHorizontally.
  ///
  /// In en, this message translates to:
  /// **'Distribute horizontally'**
  String get distributeHorizontally;

  /// No description provided for @distributeVertically.
  ///
  /// In en, this message translates to:
  /// **'Distribute vertically'**
  String get distributeVertically;

  /// No description provided for @bringToFront.
  ///
  /// In en, this message translates to:
  /// **'Bring to front'**
  String get bringToFront;

  /// No description provided for @sendToBack.
  ///
  /// In en, this message translates to:
  /// **'Send to back'**
  String get sendToBack;

  /// No description provided for @pageBackground.
  ///
  /// In en, this message translates to:
  /// **'Page background'**
  String get pageBackground;

  /// No description provided for @searchMatchContext.
  ///
  /// In en, this message translates to:
  /// **'Match context: {snippet}'**
  String searchMatchContext(Object snippet);

  /// No description provided for @exportAnnotatedPages.
  ///
  /// In en, this message translates to:
  /// **'Annotated pages ({n})'**
  String exportAnnotatedPages(Object n);

  /// No description provided for @exportNotePages.
  ///
  /// In en, this message translates to:
  /// **'Note pages ({n})'**
  String exportNotePages(Object n);

  /// No description provided for @exportBookmarkedPages.
  ///
  /// In en, this message translates to:
  /// **'Bookmarked pages ({n})'**
  String exportBookmarkedPages(Object n);

  /// No description provided for @eraserHighlighterOnly.
  ///
  /// In en, this message translates to:
  /// **'Erase highlighter only'**
  String get eraserHighlighterOnly;

  /// No description provided for @eraserSizeSmall.
  ///
  /// In en, this message translates to:
  /// **'Small eraser'**
  String get eraserSizeSmall;

  /// No description provided for @eraserSizeMedium.
  ///
  /// In en, this message translates to:
  /// **'Medium eraser'**
  String get eraserSizeMedium;

  /// No description provided for @eraserSizeLarge.
  ///
  /// In en, this message translates to:
  /// **'Large eraser'**
  String get eraserSizeLarge;

  /// No description provided for @readerHighlightSelection.
  ///
  /// In en, this message translates to:
  /// **'Highlight'**
  String get readerHighlightSelection;

  /// No description provided for @readerHighlightedNotice.
  ///
  /// In en, this message translates to:
  /// **'Highlighted selection'**
  String get readerHighlightedNotice;

  /// Jump back to the previous reading page after following a link, search hit, bookmark or outline entry.
  ///
  /// In en, this message translates to:
  /// **'Back to {page}'**
  String readerJumpBack(String page);

  /// No description provided for @outlineFilterHint.
  ///
  /// In en, this message translates to:
  /// **'Filter contents'**
  String get outlineFilterHint;

  /// No description provided for @quickShapeSnapped.
  ///
  /// In en, this message translates to:
  /// **'Snapped to shape'**
  String get quickShapeSnapped;

  /// No description provided for @brushKind.
  ///
  /// In en, this message translates to:
  /// **'Brush type'**
  String get brushKind;

  /// No description provided for @brushBallpoint.
  ///
  /// In en, this message translates to:
  /// **'Ballpoint'**
  String get brushBallpoint;

  /// No description provided for @brushFountain.
  ///
  /// In en, this message translates to:
  /// **'Fountain pen'**
  String get brushFountain;

  /// No description provided for @brushCalligraphy.
  ///
  /// In en, this message translates to:
  /// **'Brush pen'**
  String get brushCalligraphy;

  /// No description provided for @brushMarker.
  ///
  /// In en, this message translates to:
  /// **'Marker'**
  String get brushMarker;

  /// No description provided for @brushPencil.
  ///
  /// In en, this message translates to:
  /// **'Pencil'**
  String get brushPencil;

  /// No description provided for @brushDashed.
  ///
  /// In en, this message translates to:
  /// **'Dashed line'**
  String get brushDashed;

  /// No description provided for @readerTheme.
  ///
  /// In en, this message translates to:
  /// **'Reading theme'**
  String get readerTheme;

  /// No description provided for @readerThemePaper.
  ///
  /// In en, this message translates to:
  /// **'Paper'**
  String get readerThemePaper;

  /// No description provided for @readerThemeSepia.
  ///
  /// In en, this message translates to:
  /// **'Sepia'**
  String get readerThemeSepia;

  /// No description provided for @readerThemeMint.
  ///
  /// In en, this message translates to:
  /// **'Mint'**
  String get readerThemeMint;

  /// No description provided for @readerThemeDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get readerThemeDark;

  /// No description provided for @navTabAnnotations.
  ///
  /// In en, this message translates to:
  /// **'Notes'**
  String get navTabAnnotations;

  /// No description provided for @annotationsEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No annotations yet'**
  String get annotationsEmptyTitle;

  /// No description provided for @annotationsEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'Highlights, notes, and strokes you add will appear here.'**
  String get annotationsEmptyBody;

  /// No description provided for @copyAnnotationsMarkdown.
  ///
  /// In en, this message translates to:
  /// **'Copy notes as Markdown'**
  String get copyAnnotationsMarkdown;

  /// No description provided for @inkSmoothing.
  ///
  /// In en, this message translates to:
  /// **'Smoothing'**
  String get inkSmoothing;

  /// No description provided for @zoomWindow.
  ///
  /// In en, this message translates to:
  /// **'Zoom window'**
  String get zoomWindow;

  /// No description provided for @zoomWindowNextLine.
  ///
  /// In en, this message translates to:
  /// **'Next line'**
  String get zoomWindowNextLine;

  /// No description provided for @zoomWindowAdvance.
  ///
  /// In en, this message translates to:
  /// **'Advance right'**
  String get zoomWindowAdvance;

  /// No description provided for @zoomWindowBack.
  ///
  /// In en, this message translates to:
  /// **'Step left'**
  String get zoomWindowBack;

  /// No description provided for @recolorStrokes.
  ///
  /// In en, this message translates to:
  /// **'Recolor strokes'**
  String get recolorStrokes;

  /// No description provided for @convertToShape.
  ///
  /// In en, this message translates to:
  /// **'Convert to shape'**
  String get convertToShape;

  /// No description provided for @strokeStyle.
  ///
  /// In en, this message translates to:
  /// **'Stroke style'**
  String get strokeStyle;

  /// No description provided for @pageMargins.
  ///
  /// In en, this message translates to:
  /// **'Page margins'**
  String get pageMargins;

  /// No description provided for @marginsPresetNone.
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get marginsPresetNone;

  /// No description provided for @marginsPresetRight.
  ///
  /// In en, this message translates to:
  /// **'Right notes'**
  String get marginsPresetRight;

  /// No description provided for @marginsPresetBottom.
  ///
  /// In en, this message translates to:
  /// **'Bottom notes'**
  String get marginsPresetBottom;

  /// No description provided for @marginsPresetWide.
  ///
  /// In en, this message translates to:
  /// **'Wide'**
  String get marginsPresetWide;

  /// No description provided for @marginTop.
  ///
  /// In en, this message translates to:
  /// **'Top'**
  String get marginTop;

  /// No description provided for @marginRight.
  ///
  /// In en, this message translates to:
  /// **'Right'**
  String get marginRight;

  /// No description provided for @marginBottom.
  ///
  /// In en, this message translates to:
  /// **'Bottom'**
  String get marginBottom;

  /// No description provided for @marginLeft.
  ///
  /// In en, this message translates to:
  /// **'Left'**
  String get marginLeft;

  /// No description provided for @exportPdfPreserveText.
  ///
  /// In en, this message translates to:
  /// **'Preserve searchable text'**
  String get exportPdfPreserveText;

  /// No description provided for @exportPdfPreserveTextHint.
  ///
  /// In en, this message translates to:
  /// **'Keep original PDF text selectable and searchable'**
  String get exportPdfPreserveTextHint;

  /// No description provided for @epubReflowMode.
  ///
  /// In en, this message translates to:
  /// **'Reflow reading'**
  String get epubReflowMode;

  /// No description provided for @epubFixedMode.
  ///
  /// In en, this message translates to:
  /// **'Fixed page'**
  String get epubFixedMode;

  /// No description provided for @epubThemePaper.
  ///
  /// In en, this message translates to:
  /// **'Paper'**
  String get epubThemePaper;

  /// No description provided for @epubThemeSepia.
  ///
  /// In en, this message translates to:
  /// **'Sepia'**
  String get epubThemeSepia;

  /// No description provided for @epubThemeMint.
  ///
  /// In en, this message translates to:
  /// **'Green'**
  String get epubThemeMint;

  /// No description provided for @epubThemeDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get epubThemeDark;

  /// No description provided for @scrollAnnotate.
  ///
  /// In en, this message translates to:
  /// **'Scroll annotate'**
  String get scrollAnnotate;

  /// No description provided for @scrollBrowse.
  ///
  /// In en, this message translates to:
  /// **'Scroll'**
  String get scrollBrowse;

  /// No description provided for @bgCornell.
  ///
  /// In en, this message translates to:
  /// **'Cornell'**
  String get bgCornell;

  /// No description provided for @bgTodo.
  ///
  /// In en, this message translates to:
  /// **'Checklist'**
  String get bgTodo;

  /// No description provided for @bgMusic.
  ///
  /// In en, this message translates to:
  /// **'Music staff'**
  String get bgMusic;

  /// No description provided for @bgIsometric.
  ///
  /// In en, this message translates to:
  /// **'Isometric'**
  String get bgIsometric;

  /// No description provided for @splitScreenOpen.
  ///
  /// In en, this message translates to:
  /// **'Split screen'**
  String get splitScreenOpen;

  /// No description provided for @splitScreenClose.
  ///
  /// In en, this message translates to:
  /// **'Close split screen'**
  String get splitScreenClose;

  /// No description provided for @splitScreenSwap.
  ///
  /// In en, this message translates to:
  /// **'Swap panes'**
  String get splitScreenSwap;

  /// No description provided for @splitNotesSuffix.
  ///
  /// In en, this message translates to:
  /// **'Notes'**
  String get splitNotesSuffix;

  /// No description provided for @focusMode.
  ///
  /// In en, this message translates to:
  /// **'Focus mode'**
  String get focusMode;

  /// No description provided for @exitFocusMode.
  ///
  /// In en, this message translates to:
  /// **'Exit focus mode'**
  String get exitFocusMode;

  /// No description provided for @documentDetails.
  ///
  /// In en, this message translates to:
  /// **'Document details'**
  String get documentDetails;

  /// No description provided for @documentType.
  ///
  /// In en, this message translates to:
  /// **'Type'**
  String get documentType;

  /// No description provided for @documentAuthor.
  ///
  /// In en, this message translates to:
  /// **'Author'**
  String get documentAuthor;

  /// No description provided for @documentAnnotations.
  ///
  /// In en, this message translates to:
  /// **'Annotations'**
  String get documentAnnotations;

  /// No description provided for @navLibrary.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get navLibrary;

  /// No description provided for @navTodo.
  ///
  /// In en, this message translates to:
  /// **'To Do'**
  String get navTodo;

  /// No description provided for @navMemo.
  ///
  /// In en, this message translates to:
  /// **'Memos'**
  String get navMemo;

  /// No description provided for @todoMyDay.
  ///
  /// In en, this message translates to:
  /// **'My Day'**
  String get todoMyDay;

  /// No description provided for @todoImportant.
  ///
  /// In en, this message translates to:
  /// **'Important'**
  String get todoImportant;

  /// No description provided for @todoPlanned.
  ///
  /// In en, this message translates to:
  /// **'Planned'**
  String get todoPlanned;

  /// No description provided for @todoAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get todoAll;

  /// No description provided for @todoTasks.
  ///
  /// In en, this message translates to:
  /// **'Tasks'**
  String get todoTasks;

  /// No description provided for @todoLists.
  ///
  /// In en, this message translates to:
  /// **'Lists'**
  String get todoLists;

  /// No description provided for @todoNewList.
  ///
  /// In en, this message translates to:
  /// **'New list'**
  String get todoNewList;

  /// No description provided for @todoRenameList.
  ///
  /// In en, this message translates to:
  /// **'Rename list'**
  String get todoRenameList;

  /// No description provided for @todoDeleteList.
  ///
  /// In en, this message translates to:
  /// **'Delete list'**
  String get todoDeleteList;

  /// No description provided for @todoDeleteListConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete this list? Tasks inside can be moved back to Tasks.'**
  String get todoDeleteListConfirm;

  /// No description provided for @todoDeleteListAndTasks.
  ///
  /// In en, this message translates to:
  /// **'Delete list and tasks'**
  String get todoDeleteListAndTasks;

  /// No description provided for @todoKeepTasks.
  ///
  /// In en, this message translates to:
  /// **'Move tasks to Tasks'**
  String get todoKeepTasks;

  /// No description provided for @todoListNameHint.
  ///
  /// In en, this message translates to:
  /// **'List name'**
  String get todoListNameHint;

  /// No description provided for @todoAddTaskHint.
  ///
  /// In en, this message translates to:
  /// **'Add a task'**
  String get todoAddTaskHint;

  /// No description provided for @todoSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search tasks'**
  String get todoSearchHint;

  /// No description provided for @todoCompletedSection.
  ///
  /// In en, this message translates to:
  /// **'Completed ({count})'**
  String todoCompletedSection(int count);

  /// No description provided for @todoEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'All clear'**
  String get todoEmptyTitle;

  /// No description provided for @todoEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'Add a task below to start organizing your day.'**
  String get todoEmptyBody;

  /// No description provided for @todoAddToMyDay.
  ///
  /// In en, this message translates to:
  /// **'Add to My Day'**
  String get todoAddToMyDay;

  /// No description provided for @todoRemoveFromMyDay.
  ///
  /// In en, this message translates to:
  /// **'Remove from My Day'**
  String get todoRemoveFromMyDay;

  /// No description provided for @todoAddedToMyDay.
  ///
  /// In en, this message translates to:
  /// **'Added to My Day'**
  String get todoAddedToMyDay;

  /// No description provided for @todoMarkComplete.
  ///
  /// In en, this message translates to:
  /// **'Complete'**
  String get todoMarkComplete;

  /// No description provided for @todoMarkIncomplete.
  ///
  /// In en, this message translates to:
  /// **'Reopen'**
  String get todoMarkIncomplete;

  /// No description provided for @todoDeleteSelectedConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete {count} selected task(s) permanently?'**
  String todoDeleteSelectedConfirm(int count);

  /// No description provided for @todoAddDueDate.
  ///
  /// In en, this message translates to:
  /// **'Add due date'**
  String get todoAddDueDate;

  /// No description provided for @todoDueToday.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get todoDueToday;

  /// No description provided for @todoDueTomorrow.
  ///
  /// In en, this message translates to:
  /// **'Tomorrow'**
  String get todoDueTomorrow;

  /// No description provided for @todoDueNextWeek.
  ///
  /// In en, this message translates to:
  /// **'Next week'**
  String get todoDueNextWeek;

  /// No description provided for @todoPickDate.
  ///
  /// In en, this message translates to:
  /// **'Pick a date'**
  String get todoPickDate;

  /// No description provided for @todoClearDate.
  ///
  /// In en, this message translates to:
  /// **'Remove due date'**
  String get todoClearDate;

  /// No description provided for @todoAddStepHint.
  ///
  /// In en, this message translates to:
  /// **'Add step'**
  String get todoAddStepHint;

  /// No description provided for @todoNoteHint.
  ///
  /// In en, this message translates to:
  /// **'Add note'**
  String get todoNoteHint;

  /// No description provided for @todoMoveToList.
  ///
  /// In en, this message translates to:
  /// **'Move to list'**
  String get todoMoveToList;

  /// No description provided for @todoTaskDetail.
  ///
  /// In en, this message translates to:
  /// **'Task details'**
  String get todoTaskDetail;

  /// No description provided for @todoDeleteTask.
  ///
  /// In en, this message translates to:
  /// **'Delete task'**
  String get todoDeleteTask;

  /// No description provided for @todoCreatedOn.
  ///
  /// In en, this message translates to:
  /// **'Created {date}'**
  String todoCreatedOn(String date);

  /// No description provided for @memoTitle.
  ///
  /// In en, this message translates to:
  /// **'Memos'**
  String get memoTitle;

  /// No description provided for @memoSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search memos'**
  String get memoSearchHint;

  /// No description provided for @memoPinnedOnly.
  ///
  /// In en, this message translates to:
  /// **'Pinned'**
  String get memoPinnedOnly;

  /// No description provided for @memoComposerHint.
  ///
  /// In en, this message translates to:
  /// **'Jot a memo (Markdown supported)…'**
  String get memoComposerHint;

  /// No description provided for @memoAddImage.
  ///
  /// In en, this message translates to:
  /// **'Add image'**
  String get memoAddImage;

  /// No description provided for @memoAddAttachment.
  ///
  /// In en, this message translates to:
  /// **'Add attachment'**
  String get memoAddAttachment;

  /// No description provided for @memoMarkdownBar.
  ///
  /// In en, this message translates to:
  /// **'Markdown formatting'**
  String get memoMarkdownBar;

  /// No description provided for @memoEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'Talk to yourself'**
  String get memoEmptyTitle;

  /// No description provided for @memoEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'Send quick thoughts, Markdown snippets, images, or files like an IM chat. Tap any bubble to edit full details.'**
  String get memoEmptyBody;

  /// No description provided for @memoHasDetail.
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get memoHasDetail;

  /// No description provided for @memoDetailTitle.
  ///
  /// In en, this message translates to:
  /// **'Memo details'**
  String get memoDetailTitle;

  /// No description provided for @memoBasicSection.
  ///
  /// In en, this message translates to:
  /// **'Message bubble (Basic)'**
  String get memoBasicSection;

  /// No description provided for @memoDetailSection.
  ///
  /// In en, this message translates to:
  /// **'Detail note'**
  String get memoDetailSection;

  /// No description provided for @memoBasicHint.
  ///
  /// In en, this message translates to:
  /// **'Bubble text (supports Markdown)…'**
  String get memoBasicHint;

  /// No description provided for @memoDetailHint.
  ///
  /// In en, this message translates to:
  /// **'Write full detail notes in Markdown…'**
  String get memoDetailHint;

  /// No description provided for @memoEditMode.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get memoEditMode;

  /// No description provided for @memoPreviewMode.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get memoPreviewMode;

  /// No description provided for @memoPin.
  ///
  /// In en, this message translates to:
  /// **'Pin'**
  String get memoPin;

  /// No description provided for @memoUnpin.
  ///
  /// In en, this message translates to:
  /// **'Unpin'**
  String get memoUnpin;

  /// No description provided for @memoCopyMarkdown.
  ///
  /// In en, this message translates to:
  /// **'Copy Markdown'**
  String get memoCopyMarkdown;

  /// No description provided for @memoPromoteToNote.
  ///
  /// In en, this message translates to:
  /// **'Move to Library notes'**
  String get memoPromoteToNote;

  /// No description provided for @memoPromotedSuccess.
  ///
  /// In en, this message translates to:
  /// **'Moved to Library notes'**
  String get memoPromotedSuccess;

  /// No description provided for @memoDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete memo'**
  String get memoDelete;

  /// No description provided for @memoDeleteConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete this memo and all its attachments permanently?'**
  String get memoDeleteConfirm;

  /// No description provided for @memoDeleteSelectedConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete {count} selected memo(s) and all their attachments permanently?'**
  String memoDeleteSelectedConfirm(int count);

  /// No description provided for @memoToday.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get memoToday;

  /// No description provided for @memoYesterday.
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get memoYesterday;

  /// No description provided for @memoImagesCount.
  ///
  /// In en, this message translates to:
  /// **'{count} image(s)'**
  String memoImagesCount(int count);

  /// No description provided for @memoFilesCount.
  ///
  /// In en, this message translates to:
  /// **'{count} file(s)'**
  String memoFilesCount(int count);

  /// No description provided for @memoSaving.
  ///
  /// In en, this message translates to:
  /// **'Saving…'**
  String get memoSaving;

  /// No description provided for @savedToMemoNotice.
  ///
  /// In en, this message translates to:
  /// **'Saved to Memos'**
  String get savedToMemoNotice;

  /// No description provided for @addedToTodoNotice.
  ///
  /// In en, this message translates to:
  /// **'Added to To Do'**
  String get addedToTodoNotice;

  /// No description provided for @memoCreateTodo.
  ///
  /// In en, this message translates to:
  /// **'Create To Do'**
  String get memoCreateTodo;

  /// No description provided for @memoCreatedTodoNotice.
  ///
  /// In en, this message translates to:
  /// **'Created To Do task'**
  String get memoCreatedTodoNotice;

  /// No description provided for @memoTagsAll.
  ///
  /// In en, this message translates to:
  /// **'All tags'**
  String get memoTagsAll;

  /// No description provided for @memoTagsTitle.
  ///
  /// In en, this message translates to:
  /// **'Tags'**
  String get memoTagsTitle;

  /// No description provided for @memoInsertTag.
  ///
  /// In en, this message translates to:
  /// **'Insert #tag'**
  String get memoInsertTag;

  /// No description provided for @memoLoadEarlier.
  ///
  /// In en, this message translates to:
  /// **'Load earlier memos'**
  String get memoLoadEarlier;

  /// No description provided for @searchScopeThisTab.
  ///
  /// In en, this message translates to:
  /// **'This tab'**
  String get searchScopeThisTab;

  /// No description provided for @searchScopeAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get searchScopeAll;

  /// No description provided for @searchSectionDocuments.
  ///
  /// In en, this message translates to:
  /// **'Documents'**
  String get searchSectionDocuments;

  /// No description provided for @searchSectionTodos.
  ///
  /// In en, this message translates to:
  /// **'To Do'**
  String get searchSectionTodos;

  /// No description provided for @searchSectionMemos.
  ///
  /// In en, this message translates to:
  /// **'Memos'**
  String get searchSectionMemos;

  /// No description provided for @sourceLinkOpenFailed.
  ///
  /// In en, this message translates to:
  /// **'Linked source is no longer available'**
  String get sourceLinkOpenFailed;

  /// No description provided for @todoRepeat.
  ///
  /// In en, this message translates to:
  /// **'Repeat'**
  String get todoRepeat;

  /// No description provided for @todoRepeatNone.
  ///
  /// In en, this message translates to:
  /// **'Never'**
  String get todoRepeatNone;

  /// No description provided for @todoRepeatDaily.
  ///
  /// In en, this message translates to:
  /// **'Daily'**
  String get todoRepeatDaily;

  /// No description provided for @todoRepeatWeekdays.
  ///
  /// In en, this message translates to:
  /// **'Weekdays'**
  String get todoRepeatWeekdays;

  /// No description provided for @todoRepeatWeekly.
  ///
  /// In en, this message translates to:
  /// **'Weekly'**
  String get todoRepeatWeekly;

  /// No description provided for @todoRepeatMonthly.
  ///
  /// In en, this message translates to:
  /// **'Monthly'**
  String get todoRepeatMonthly;

  /// No description provided for @todoSuggestions.
  ///
  /// In en, this message translates to:
  /// **'Suggestions'**
  String get todoSuggestions;

  /// No description provided for @todoSuggestionsEmpty.
  ///
  /// In en, this message translates to:
  /// **'You\'re all caught up!'**
  String get todoSuggestionsEmpty;

  /// No description provided for @paperTone.
  ///
  /// In en, this message translates to:
  /// **'Paper tone'**
  String get paperTone;

  /// No description provided for @paperTonePaper.
  ///
  /// In en, this message translates to:
  /// **'Warm white'**
  String get paperTonePaper;

  /// No description provided for @paperToneIvory.
  ///
  /// In en, this message translates to:
  /// **'Ivory'**
  String get paperToneIvory;

  /// No description provided for @paperToneSage.
  ///
  /// In en, this message translates to:
  /// **'Sage'**
  String get paperToneSage;

  /// No description provided for @paperToneSlate.
  ///
  /// In en, this message translates to:
  /// **'Dark slate'**
  String get paperToneSlate;

  /// No description provided for @pageMultiSelect.
  ///
  /// In en, this message translates to:
  /// **'Select pages'**
  String get pageMultiSelect;

  /// No description provided for @pageBulkDuplicate.
  ///
  /// In en, this message translates to:
  /// **'Duplicate'**
  String get pageBulkDuplicate;

  /// No description provided for @pageBulkDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get pageBulkDelete;

  /// No description provided for @inlineEditExpand.
  ///
  /// In en, this message translates to:
  /// **'Full editor'**
  String get inlineEditExpand;

  /// No description provided for @memoSketchAction.
  ///
  /// In en, this message translates to:
  /// **'Sketch'**
  String get memoSketchAction;

  /// No description provided for @memoSketchTitle.
  ///
  /// In en, this message translates to:
  /// **'Quick sketch'**
  String get memoSketchTitle;

  /// No description provided for @memoSketchDone.
  ///
  /// In en, this message translates to:
  /// **'Attach sketch'**
  String get memoSketchDone;

  /// No description provided for @memoSketchClear.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get memoSketchClear;

  /// No description provided for @readerSmartCrop.
  ///
  /// In en, this message translates to:
  /// **'Fit text width'**
  String get readerSmartCrop;

  /// No description provided for @readerSmartCropUnavailable.
  ///
  /// In en, this message translates to:
  /// **'No text bounds available on this page'**
  String get readerSmartCropUnavailable;

  /// No description provided for @brushTape.
  ///
  /// In en, this message translates to:
  /// **'Study tape'**
  String get brushTape;

  /// No description provided for @tapeRevealAll.
  ///
  /// In en, this message translates to:
  /// **'Reveal tape'**
  String get tapeRevealAll;

  /// No description provided for @tapeCoverAll.
  ///
  /// In en, this message translates to:
  /// **'Cover tape'**
  String get tapeCoverAll;

  /// No description provided for @toolLaser.
  ///
  /// In en, this message translates to:
  /// **'Laser pointer'**
  String get toolLaser;

  /// No description provided for @exportPdfTapeMode.
  ///
  /// In en, this message translates to:
  /// **'Study tape'**
  String get exportPdfTapeMode;

  /// No description provided for @exportPdfTapeCovered.
  ///
  /// In en, this message translates to:
  /// **'Quiz (covered)'**
  String get exportPdfTapeCovered;

  /// No description provided for @exportPdfTapeRevealed.
  ///
  /// In en, this message translates to:
  /// **'Answer key'**
  String get exportPdfTapeRevealed;

  /// No description provided for @exportPdfTapeHidden.
  ///
  /// In en, this message translates to:
  /// **'Clean print'**
  String get exportPdfTapeHidden;

  /// No description provided for @readerEtaMinutes.
  ///
  /// In en, this message translates to:
  /// **'~{minutes} min left'**
  String readerEtaMinutes(int minutes);

  /// No description provided for @readerEtaLessThanMin.
  ///
  /// In en, this message translates to:
  /// **'< 1 min left'**
  String get readerEtaLessThanMin;

  /// No description provided for @stampsTitle.
  ///
  /// In en, this message translates to:
  /// **'Stamps & diagrams'**
  String get stampsTitle;

  /// No description provided for @stampsBuiltIn.
  ///
  /// In en, this message translates to:
  /// **'Built-in'**
  String get stampsBuiltIn;

  /// No description provided for @stampsCustom.
  ///
  /// In en, this message translates to:
  /// **'My stamps'**
  String get stampsCustom;

  /// No description provided for @stampsEmptyCustom.
  ///
  /// In en, this message translates to:
  /// **'Select strokes with Lasso and choose \"Save as stamp\" to build your library.'**
  String get stampsEmptyCustom;

  /// No description provided for @stampSaveSelection.
  ///
  /// In en, this message translates to:
  /// **'Save as stamp'**
  String get stampSaveSelection;

  /// No description provided for @stampNameHint.
  ///
  /// In en, this message translates to:
  /// **'Stamp name'**
  String get stampNameHint;

  /// No description provided for @stampSavedNotice.
  ///
  /// In en, this message translates to:
  /// **'Saved to My stamps'**
  String get stampSavedNotice;

  /// No description provided for @stampDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete stamp'**
  String get stampDelete;

  /// No description provided for @stampLimitReached.
  ///
  /// In en, this message translates to:
  /// **'Up to 12 custom stamps supported'**
  String get stampLimitReached;

  /// No description provided for @stampStar.
  ///
  /// In en, this message translates to:
  /// **'Star'**
  String get stampStar;

  /// No description provided for @stampImportant.
  ///
  /// In en, this message translates to:
  /// **'Important'**
  String get stampImportant;

  /// No description provided for @stampQuestion.
  ///
  /// In en, this message translates to:
  /// **'Question'**
  String get stampQuestion;

  /// No description provided for @stampCheck.
  ///
  /// In en, this message translates to:
  /// **'Check'**
  String get stampCheck;

  /// No description provided for @stampCallout.
  ///
  /// In en, this message translates to:
  /// **'Callout'**
  String get stampCallout;

  /// No description provided for @stampBracket.
  ///
  /// In en, this message translates to:
  /// **'Bracket'**
  String get stampBracket;

  /// No description provided for @stampAxes.
  ///
  /// In en, this message translates to:
  /// **'2D Axes'**
  String get stampAxes;

  /// No description provided for @stampVenn.
  ///
  /// In en, this message translates to:
  /// **'Venn'**
  String get stampVenn;

  /// No description provided for @stampDiamond.
  ///
  /// In en, this message translates to:
  /// **'Flowchart'**
  String get stampDiamond;

  /// No description provided for @stampRightTriangle.
  ///
  /// In en, this message translates to:
  /// **'Right triangle'**
  String get stampRightTriangle;

  /// No description provided for @navTabLinks.
  ///
  /// In en, this message translates to:
  /// **'Links'**
  String get navTabLinks;

  /// No description provided for @backlinksTitle.
  ///
  /// In en, this message translates to:
  /// **'Knowledge links'**
  String get backlinksTitle;

  /// No description provided for @backlinksAllPages.
  ///
  /// In en, this message translates to:
  /// **'All pages'**
  String get backlinksAllPages;

  /// No description provided for @backlinksThisPage.
  ///
  /// In en, this message translates to:
  /// **'Page {label}'**
  String backlinksThisPage(String label);

  /// No description provided for @backlinksEmpty.
  ///
  /// In en, this message translates to:
  /// **'Select text in Reader to create linked Memos or Tasks — they will appear here automatically.'**
  String get backlinksEmpty;

  /// No description provided for @backlinksMemos.
  ///
  /// In en, this message translates to:
  /// **'Memos'**
  String get backlinksMemos;

  /// No description provided for @backlinksTodos.
  ///
  /// In en, this message translates to:
  /// **'Tasks'**
  String get backlinksTodos;

  /// No description provided for @toolRuler.
  ///
  /// In en, this message translates to:
  /// **'Ruler'**
  String get toolRuler;

  /// No description provided for @rulerHide.
  ///
  /// In en, this message translates to:
  /// **'Hide ruler'**
  String get rulerHide;

  /// No description provided for @mathComposerToggle.
  ///
  /// In en, this message translates to:
  /// **'Formulas'**
  String get mathComposerToggle;

  /// No description provided for @mathCatCommon.
  ///
  /// In en, this message translates to:
  /// **'Basic'**
  String get mathCatCommon;

  /// No description provided for @mathCatCalculus.
  ///
  /// In en, this message translates to:
  /// **'Calculus'**
  String get mathCatCalculus;

  /// No description provided for @mathCatAlgebra.
  ///
  /// In en, this message translates to:
  /// **'Matrices'**
  String get mathCatAlgebra;

  /// No description provided for @mathCatGreek.
  ///
  /// In en, this message translates to:
  /// **'Greek'**
  String get mathCatGreek;

  /// No description provided for @mathCatRelations.
  ///
  /// In en, this message translates to:
  /// **'Symbols'**
  String get mathCatRelations;

  /// No description provided for @markdownStatsSummary.
  ///
  /// In en, this message translates to:
  /// **'{words} words · ~{minutes} min'**
  String markdownStatsSummary(int words, int minutes);

  /// No description provided for @markdownHeadingsCount.
  ///
  /// In en, this message translates to:
  /// **'{count} headings'**
  String markdownHeadingsCount(int count);

  /// No description provided for @workspaceHealthTitle.
  ///
  /// In en, this message translates to:
  /// **'Storage & health'**
  String get workspaceHealthTitle;

  /// No description provided for @workspaceHealthOk.
  ///
  /// In en, this message translates to:
  /// **'Database integrity verified'**
  String get workspaceHealthOk;

  /// No description provided for @workspaceHealthIssue.
  ///
  /// In en, this message translates to:
  /// **'Integrity warning detected'**
  String get workspaceHealthIssue;

  /// No description provided for @workspaceHealthBooks.
  ///
  /// In en, this message translates to:
  /// **'Books'**
  String get workspaceHealthBooks;

  /// No description provided for @workspaceHealthNotes.
  ///
  /// In en, this message translates to:
  /// **'Notes'**
  String get workspaceHealthNotes;

  /// No description provided for @workspaceHealthCatalog.
  ///
  /// In en, this message translates to:
  /// **'Index & WAL'**
  String get workspaceHealthCatalog;

  /// No description provided for @workspaceHealthOrphanFiles.
  ///
  /// In en, this message translates to:
  /// **'Orphan files: {count}'**
  String workspaceHealthOrphanFiles(int count);

  /// No description provided for @workspaceHealthOptimize.
  ///
  /// In en, this message translates to:
  /// **'Optimize storage'**
  String get workspaceHealthOptimize;

  /// No description provided for @workspaceHealthOptimized.
  ///
  /// In en, this message translates to:
  /// **'Storage optimized ({saved} reclaimed)'**
  String workspaceHealthOptimized(String saved);

  /// No description provided for @coverStudioTitle.
  ///
  /// In en, this message translates to:
  /// **'Customize cover'**
  String get coverStudioTitle;

  /// No description provided for @coverStylePagePreview.
  ///
  /// In en, this message translates to:
  /// **'Page 1'**
  String get coverStylePagePreview;

  /// No description provided for @coverStyleClassic.
  ///
  /// In en, this message translates to:
  /// **'Classic'**
  String get coverStyleClassic;

  /// No description provided for @coverStyleBand.
  ///
  /// In en, this message translates to:
  /// **'Band'**
  String get coverStyleBand;

  /// No description provided for @coverStyleLinen.
  ///
  /// In en, this message translates to:
  /// **'Linen'**
  String get coverStyleLinen;

  /// No description provided for @coverStyleMinimal.
  ///
  /// In en, this message translates to:
  /// **'Minimal'**
  String get coverStyleMinimal;

  /// No description provided for @coverStyleLeather.
  ///
  /// In en, this message translates to:
  /// **'Journal'**
  String get coverStyleLeather;

  /// No description provided for @vaultBackupTitle.
  ///
  /// In en, this message translates to:
  /// **'Local vault backup'**
  String get vaultBackupTitle;

  /// No description provided for @vaultBackupExport.
  ///
  /// In en, this message translates to:
  /// **'Export backup'**
  String get vaultBackupExport;

  /// No description provided for @vaultBackupRestore.
  ///
  /// In en, this message translates to:
  /// **'Restore backup'**
  String get vaultBackupRestore;

  /// No description provided for @vaultBackupExportSuccess.
  ///
  /// In en, this message translates to:
  /// **'Backup saved ({count} docs, {size})'**
  String vaultBackupExportSuccess(int count, String size);

  /// No description provided for @vaultBackupRestoreTitle.
  ///
  /// In en, this message translates to:
  /// **'Restore workspace backup?'**
  String get vaultBackupRestoreTitle;

  /// No description provided for @vaultBackupRestoreBody.
  ///
  /// In en, this message translates to:
  /// **'This backup contains {count} documents ({size}). Your current workspace will be safely archived before restoring.'**
  String vaultBackupRestoreBody(int count, String size);

  /// No description provided for @vaultBackupRestoreConfirm.
  ///
  /// In en, this message translates to:
  /// **'Restore'**
  String get vaultBackupRestoreConfirm;

  /// No description provided for @vaultBackupRestoreSuccess.
  ///
  /// In en, this message translates to:
  /// **'Workspace restored ({count} docs)'**
  String vaultBackupRestoreSuccess(int count);

  /// No description provided for @vaultBackupInvalid.
  ///
  /// In en, this message translates to:
  /// **'Invalid or corrupted backup file'**
  String get vaultBackupInvalid;

  /// No description provided for @wikiLinkCreateTitle.
  ///
  /// In en, this message translates to:
  /// **'Create linked note?'**
  String get wikiLinkCreateTitle;

  /// No description provided for @wikiLinkCreateBody.
  ///
  /// In en, this message translates to:
  /// **'No note titled \"{title}\" exists yet. Create and open it now?'**
  String wikiLinkCreateBody(String title);

  /// No description provided for @wikiLinkNotFound.
  ///
  /// In en, this message translates to:
  /// **'Note \"{title}\" not found'**
  String wikiLinkNotFound(String title);

  /// No description provided for @backlinksMentions.
  ///
  /// In en, this message translates to:
  /// **'Wiki-Link Mentions'**
  String get backlinksMentions;

  /// No description provided for @copyPageLink.
  ///
  /// In en, this message translates to:
  /// **'Copy page link'**
  String get copyPageLink;

  /// No description provided for @pageLinkCopied.
  ///
  /// In en, this message translates to:
  /// **'Page link copied'**
  String get pageLinkCopied;

  /// No description provided for @wikiLinkPeekOpenInSplit.
  ///
  /// In en, this message translates to:
  /// **'Split view'**
  String get wikiLinkPeekOpenInSplit;

  /// No description provided for @wikiLinkPeekCreate.
  ///
  /// In en, this message translates to:
  /// **'Create note'**
  String get wikiLinkPeekCreate;

  /// No description provided for @wikiLinkPeekMissing.
  ///
  /// In en, this message translates to:
  /// **'This note does not exist yet.'**
  String get wikiLinkPeekMissing;

  /// No description provided for @wikiLinkPeekEmpty.
  ///
  /// In en, this message translates to:
  /// **'No text preview on this page yet.'**
  String get wikiLinkPeekEmpty;

  /// No description provided for @wikiLinkPeekPageBadge.
  ///
  /// In en, this message translates to:
  /// **'Page {page} of {total}'**
  String wikiLinkPeekPageBadge(int page, int total);

  /// No description provided for @studyBoardSuffix.
  ///
  /// In en, this message translates to:
  /// **'Study Board'**
  String get studyBoardSuffix;

  /// No description provided for @connectSelectedCards.
  ///
  /// In en, this message translates to:
  /// **'Connect cards'**
  String get connectSelectedCards;

  /// No description provided for @connectedCardsNotice.
  ///
  /// In en, this message translates to:
  /// **'Connected {count} link(s)'**
  String connectedCardsNotice(int count);

  /// No description provided for @copySelectionOutline.
  ///
  /// In en, this message translates to:
  /// **'Copy outline'**
  String get copySelectionOutline;

  /// No description provided for @selectionOutlineCopied.
  ///
  /// In en, this message translates to:
  /// **'Synthesis outline copied'**
  String get selectionOutlineCopied;

  /// No description provided for @regionSnapshotTitle.
  ///
  /// In en, this message translates to:
  /// **'Clip region'**
  String get regionSnapshotTitle;

  /// No description provided for @regionSnapshotHint.
  ///
  /// In en, this message translates to:
  /// **'Drag corners to frame a diagram, equation, or passage'**
  String get regionSnapshotHint;

  /// No description provided for @autoArrangeCards.
  ///
  /// In en, this message translates to:
  /// **'Auto-arrange'**
  String get autoArrangeCards;

  /// No description provided for @autoArrangedNotice.
  ///
  /// In en, this message translates to:
  /// **'Arranged {count} card(s)'**
  String autoArrangedNotice(int count);

  /// No description provided for @errorLayerLocked.
  ///
  /// In en, this message translates to:
  /// **'All layers on the Study Board are locked or hidden.'**
  String get errorLayerLocked;

  /// No description provided for @cardTintAction.
  ///
  /// In en, this message translates to:
  /// **'Card tint'**
  String get cardTintAction;

  /// No description provided for @cardTintNone.
  ///
  /// In en, this message translates to:
  /// **'Transparent'**
  String get cardTintNone;

  /// No description provided for @cardTintPaper.
  ///
  /// In en, this message translates to:
  /// **'Paper card'**
  String get cardTintPaper;

  /// No description provided for @cardTintAmber.
  ///
  /// In en, this message translates to:
  /// **'Warm amber'**
  String get cardTintAmber;

  /// No description provided for @cardTintSage.
  ///
  /// In en, this message translates to:
  /// **'Sage green'**
  String get cardTintSage;

  /// No description provided for @cardTintSky.
  ///
  /// In en, this message translates to:
  /// **'Sky blue'**
  String get cardTintSky;

  /// No description provided for @cardTintLavender.
  ///
  /// In en, this message translates to:
  /// **'Lavender'**
  String get cardTintLavender;

  /// No description provided for @cardTintRose.
  ///
  /// In en, this message translates to:
  /// **'Soft rose'**
  String get cardTintRose;

  /// No description provided for @noteSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Find in document…'**
  String get noteSearchHint;

  /// No description provided for @spatialMinimap.
  ///
  /// In en, this message translates to:
  /// **'Spatial minimap'**
  String get spatialMinimap;

  /// No description provided for @todoFromNotes.
  ///
  /// In en, this message translates to:
  /// **'From Notes'**
  String get todoFromNotes;

  /// No description provided for @todoFromNotesEmpty.
  ///
  /// In en, this message translates to:
  /// **'No checklist tasks in notes or memos'**
  String get todoFromNotesEmpty;

  /// No description provided for @todoFromNotesEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'Write - [ ] tasks on any Note, Study Board card, or Memo and they appear here with 2-way sync.'**
  String get todoFromNotesEmptyBody;

  /// No description provided for @todoJumpToSource.
  ///
  /// In en, this message translates to:
  /// **'Open source'**
  String get todoJumpToSource;

  /// No description provided for @shapeDoubleArrow.
  ///
  /// In en, this message translates to:
  /// **'Double arrow'**
  String get shapeDoubleArrow;

  /// No description provided for @shapeRoundedRect.
  ///
  /// In en, this message translates to:
  /// **'Rounded rectangle'**
  String get shapeRoundedRect;

  /// No description provided for @shapeDiamond.
  ///
  /// In en, this message translates to:
  /// **'Diamond'**
  String get shapeDiamond;

  /// No description provided for @shapeTriangle.
  ///
  /// In en, this message translates to:
  /// **'Triangle'**
  String get shapeTriangle;

  /// No description provided for @scribbleToErase.
  ///
  /// In en, this message translates to:
  /// **'Scribble to erase'**
  String get scribbleToErase;

  /// No description provided for @scribbleToEraseSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Scratch back-and-forth over ink to erase without switching tools'**
  String get scribbleToEraseSubtitle;

  /// No description provided for @scribbleErased.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Erased 1 stroke} other{Erased {count} strokes}}'**
  String scribbleErased(int count);

  /// No description provided for @smartStraightHighlighter.
  ///
  /// In en, this message translates to:
  /// **'Straighten highlighter'**
  String get smartStraightHighlighter;

  /// No description provided for @smartStraightHighlighterSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Snap horizontal & vertical highlight lines cleanly on lift'**
  String get smartStraightHighlighterSubtitle;

  /// No description provided for @strokeStyleAction.
  ///
  /// In en, this message translates to:
  /// **'Ink color & width'**
  String get strokeStyleAction;

  /// No description provided for @companionPeekTitle.
  ///
  /// In en, this message translates to:
  /// **'Companion Notes'**
  String get companionPeekTitle;

  /// No description provided for @companionPeekOpenFull.
  ///
  /// In en, this message translates to:
  /// **'Open board'**
  String get companionPeekOpenFull;

  /// No description provided for @companionPeekEmpty.
  ///
  /// In en, this message translates to:
  /// **'Jot a quick note or - [ ] task below — it automatically links back to this exact page.'**
  String get companionPeekEmpty;

  /// No description provided for @companionPeekInputHint.
  ///
  /// In en, this message translates to:
  /// **'Note for p. {page}…'**
  String companionPeekInputHint(String page);

  /// No description provided for @companionPeekSave.
  ///
  /// In en, this message translates to:
  /// **'Pin to companion board'**
  String get companionPeekSave;

  /// No description provided for @audioNotesTitle.
  ///
  /// In en, this message translates to:
  /// **'Audio Notes'**
  String get audioNotesTitle;

  /// No description provided for @audioRecord.
  ///
  /// In en, this message translates to:
  /// **'Record'**
  String get audioRecord;

  /// No description provided for @audioStopSave.
  ///
  /// In en, this message translates to:
  /// **'Stop & save'**
  String get audioStopSave;

  /// No description provided for @audioPlay.
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get audioPlay;

  /// No description provided for @audioPause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get audioPause;

  /// No description provided for @audioSpeed.
  ///
  /// In en, this message translates to:
  /// **'Playback speed'**
  String get audioSpeed;

  /// No description provided for @audioSyncedStrokes.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 synced stroke} other{{count} synced strokes}}'**
  String audioSyncedStrokes(int count);

  /// No description provided for @audioEmpty.
  ///
  /// In en, this message translates to:
  /// **'Record voice notes while writing — tap any stroke during playback to jump straight to that moment.'**
  String get audioEmpty;

  /// No description provided for @audioUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Audio recording is supported on Android devices.'**
  String get audioUnsupported;

  /// No description provided for @audioRecordInterrupted.
  ///
  /// In en, this message translates to:
  /// **'Recording was interrupted. You can retry saving or discard it.'**
  String get audioRecordInterrupted;

  /// No description provided for @memoDiscardTitle.
  ///
  /// In en, this message translates to:
  /// **'Discard sketch?'**
  String get memoDiscardTitle;

  /// No description provided for @memoDiscardBody.
  ///
  /// In en, this message translates to:
  /// **'Your drawn strokes have not been attached yet.'**
  String get memoDiscardBody;

  /// No description provided for @memoDiscard.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get memoDiscard;

  /// No description provided for @audioPermissionDenied.
  ///
  /// In en, this message translates to:
  /// **'Microphone permission is required to record audio notes.'**
  String get audioPermissionDenied;

  /// No description provided for @audioDefaultTitle.
  ///
  /// In en, this message translates to:
  /// **'Recording {number}'**
  String audioDefaultTitle(int number);

  /// No description provided for @audioDeleteConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete this recording?'**
  String get audioDeleteConfirm;

  /// No description provided for @splitEmptyPickerTitle.
  ///
  /// In en, this message translates to:
  /// **'Open in split view'**
  String get splitEmptyPickerTitle;

  /// No description provided for @splitCreateCompanionNote.
  ///
  /// In en, this message translates to:
  /// **'New companion note'**
  String get splitCreateCompanionNote;

  /// No description provided for @settingsGestures.
  ///
  /// In en, this message translates to:
  /// **'Gestures'**
  String get settingsGestures;

  /// No description provided for @multiFingerGestures.
  ///
  /// In en, this message translates to:
  /// **'Multi-finger undo & redo'**
  String get multiFingerGestures;

  /// No description provided for @multiFingerGesturesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Two-finger tap to undo, three-finger tap to redo'**
  String get multiFingerGesturesSubtitle;

  /// No description provided for @quickShapeGesture.
  ///
  /// In en, this message translates to:
  /// **'QuickShape'**
  String get quickShapeGesture;

  /// No description provided for @quickShapeGestureSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Pause at the end of a stroke to snap into a clean shape'**
  String get quickShapeGestureSubtitle;

  /// No description provided for @openInBrowser.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get openInBrowser;

  /// No description provided for @openExternalLinkFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not open link in browser.'**
  String get openExternalLinkFailed;

  /// No description provided for @captureTabMemo.
  ///
  /// In en, this message translates to:
  /// **'Memo'**
  String get captureTabMemo;

  /// No description provided for @captureTabTodo.
  ///
  /// In en, this message translates to:
  /// **'To Do'**
  String get captureTabTodo;

  /// No description provided for @captureTabNote.
  ///
  /// In en, this message translates to:
  /// **'Note / Board'**
  String get captureTabNote;

  /// No description provided for @captureIncludeLink.
  ///
  /// In en, this message translates to:
  /// **'Link {link}'**
  String captureIncludeLink(String link);

  /// No description provided for @captureQuoteFormat.
  ///
  /// In en, this message translates to:
  /// **'Quote'**
  String get captureQuoteFormat;

  /// No description provided for @captureMemoHint.
  ///
  /// In en, this message translates to:
  /// **'Add your thought, edit the quote, or type #tag…'**
  String get captureMemoHint;

  /// No description provided for @captureTagHint.
  ///
  /// In en, this message translates to:
  /// **'Add tag (no spaces)'**
  String get captureTagHint;

  /// No description provided for @captureTagConflictHint.
  ///
  /// In en, this message translates to:
  /// **'Tags omit spaces & Markdown symbols so they never clash with # headings'**
  String get captureTagConflictHint;

  /// No description provided for @captureTodoTitleLabel.
  ///
  /// In en, this message translates to:
  /// **'Task title'**
  String get captureTodoTitleLabel;

  /// No description provided for @captureTodoNoteLabel.
  ///
  /// In en, this message translates to:
  /// **'Notes & excerpt'**
  String get captureTodoNoteLabel;

  /// No description provided for @captureTodoListLabel.
  ///
  /// In en, this message translates to:
  /// **'List'**
  String get captureTodoListLabel;

  /// No description provided for @captureDueNone.
  ///
  /// In en, this message translates to:
  /// **'No due date'**
  String get captureDueNone;

  /// No description provided for @captureDueTomorrow.
  ///
  /// In en, this message translates to:
  /// **'Tomorrow'**
  String get captureDueTomorrow;

  /// No description provided for @captureTargetDocLabel.
  ///
  /// In en, this message translates to:
  /// **'Destination'**
  String get captureTargetDocLabel;

  /// No description provided for @captureCurrentSplitBadge.
  ///
  /// In en, this message translates to:
  /// **'Split'**
  String get captureCurrentSplitBadge;

  /// No description provided for @captureNewNote.
  ///
  /// In en, this message translates to:
  /// **'New note'**
  String get captureNewNote;

  /// No description provided for @captureNewBoard.
  ///
  /// In en, this message translates to:
  /// **'New canvas'**
  String get captureNewBoard;

  /// No description provided for @captureNoteBodyLabel.
  ///
  /// In en, this message translates to:
  /// **'Card content (Markdown)'**
  String get captureNoteBodyLabel;

  /// No description provided for @captureSendButton.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get captureSendButton;

  /// No description provided for @captureSentToNote.
  ///
  /// In en, this message translates to:
  /// **'Added to \"{title}\"'**
  String captureSentToNote(String title);

  /// No description provided for @captureNoNotesYet.
  ///
  /// In en, this message translates to:
  /// **'No notes or canvases yet — create one below.'**
  String get captureNoNotesYet;

  /// No description provided for @captureSelection.
  ///
  /// In en, this message translates to:
  /// **'Collect to Memo / To Do / Note'**
  String get captureSelection;

  /// No description provided for @clipRegionToClipboard.
  ///
  /// In en, this message translates to:
  /// **'Clip region to clipboard'**
  String get clipRegionToClipboard;

  /// No description provided for @clippedToClipboardNotice.
  ///
  /// In en, this message translates to:
  /// **'Screenshot copied to clipboard'**
  String get clippedToClipboardNotice;

  /// No description provided for @readerSpreadRequiresWide.
  ///
  /// In en, this message translates to:
  /// **'Two-page spread requires landscape or a wider screen'**
  String get readerSpreadRequiresWide;

  /// No description provided for @readerLayoutPagedShort.
  ///
  /// In en, this message translates to:
  /// **'Paged'**
  String get readerLayoutPagedShort;

  /// No description provided for @readerLayoutScrollShort.
  ///
  /// In en, this message translates to:
  /// **'Scroll'**
  String get readerLayoutScrollShort;

  /// No description provided for @readerLayoutSpreadShort.
  ///
  /// In en, this message translates to:
  /// **'Spread'**
  String get readerLayoutSpreadShort;

  /// No description provided for @infiniteSheetLabel.
  ///
  /// In en, this message translates to:
  /// **'Sheet {current} / {total}'**
  String infiniteSheetLabel(int current, int total);

  /// No description provided for @infiniteAddSheet.
  ///
  /// In en, this message translates to:
  /// **'New sheet'**
  String get infiniteAddSheet;

  /// No description provided for @infiniteSheetsTitle.
  ///
  /// In en, this message translates to:
  /// **'Sheets'**
  String get infiniteSheetsTitle;

  /// No description provided for @infiniteSheetDefaultName.
  ///
  /// In en, this message translates to:
  /// **'Sheet {index}'**
  String infiniteSheetDefaultName(int index);

  /// No description provided for @renameSheet.
  ///
  /// In en, this message translates to:
  /// **'Rename sheet'**
  String get renameSheet;

  /// No description provided for @renamePage.
  ///
  /// In en, this message translates to:
  /// **'Rename page'**
  String get renamePage;

  /// No description provided for @sheetNameHint.
  ///
  /// In en, this message translates to:
  /// **'Sheet name (leave empty for default)'**
  String get sheetNameHint;

  /// No description provided for @infiniteResetOrigin.
  ///
  /// In en, this message translates to:
  /// **'Back to top-left origin'**
  String get infiniteResetOrigin;

  /// No description provided for @outlineExpand.
  ///
  /// In en, this message translates to:
  /// **'Expand section'**
  String get outlineExpand;

  /// No description provided for @outlineCollapse.
  ///
  /// In en, this message translates to:
  /// **'Collapse section'**
  String get outlineCollapse;

  /// No description provided for @coverColorTerracotta.
  ///
  /// In en, this message translates to:
  /// **'Terracotta'**
  String get coverColorTerracotta;

  /// No description provided for @coverColorForestPine.
  ///
  /// In en, this message translates to:
  /// **'Forest Pine'**
  String get coverColorForestPine;

  /// No description provided for @coverColorPrussianNavy.
  ///
  /// In en, this message translates to:
  /// **'Prussian Navy'**
  String get coverColorPrussianNavy;

  /// No description provided for @coverColorWarmOchre.
  ///
  /// In en, this message translates to:
  /// **'Warm Ochre'**
  String get coverColorWarmOchre;

  /// No description provided for @coverColorPlumSlate.
  ///
  /// In en, this message translates to:
  /// **'Plum Slate'**
  String get coverColorPlumSlate;

  /// No description provided for @coverColorCharcoalInk.
  ///
  /// In en, this message translates to:
  /// **'Charcoal Ink'**
  String get coverColorCharcoalInk;

  /// No description provided for @coverColorAegeanTeal.
  ///
  /// In en, this message translates to:
  /// **'Aegean Teal'**
  String get coverColorAegeanTeal;

  /// No description provided for @coverColorDustyRose.
  ///
  /// In en, this message translates to:
  /// **'Dusty Rose'**
  String get coverColorDustyRose;

  /// No description provided for @pageShort.
  ///
  /// In en, this message translates to:
  /// **'p. {page}'**
  String pageShort(String page);

  /// No description provided for @noFavorites.
  ///
  /// In en, this message translates to:
  /// **'No favorites yet'**
  String get noFavorites;

  /// No description provided for @noFavoritesBody.
  ///
  /// In en, this message translates to:
  /// **'Star any book or note to keep it pinned here.'**
  String get noFavoritesBody;

  /// No description provided for @searchInNote.
  ///
  /// In en, this message translates to:
  /// **'Search in note'**
  String get searchInNote;

  /// No description provided for @newOutline.
  ///
  /// In en, this message translates to:
  /// **'Outline notebook'**
  String get newOutline;

  /// No description provided for @newOutlineTitle.
  ///
  /// In en, this message translates to:
  /// **'New outline notebook'**
  String get newOutlineTitle;

  /// No description provided for @kindOutline.
  ///
  /// In en, this message translates to:
  /// **'Outline'**
  String get kindOutline;

  /// No description provided for @documentTitleDefaultOutline.
  ///
  /// In en, this message translates to:
  /// **'Untitled wiki'**
  String get documentTitleDefaultOutline;

  /// No description provided for @importMarkdownFolder.
  ///
  /// In en, this message translates to:
  /// **'Import Markdown folder'**
  String get importMarkdownFolder;

  /// No description provided for @outlineReadMode.
  ///
  /// In en, this message translates to:
  /// **'Read mode'**
  String get outlineReadMode;

  /// No description provided for @outlineEditMode.
  ///
  /// In en, this message translates to:
  /// **'Edit mode'**
  String get outlineEditMode;

  /// No description provided for @outlineFullWidth.
  ///
  /// In en, this message translates to:
  /// **'Full width'**
  String get outlineFullWidth;

  /// No description provided for @outlineReadableWidth.
  ///
  /// In en, this message translates to:
  /// **'Readable width'**
  String get outlineReadableWidth;

  /// No description provided for @outlineFindInPage.
  ///
  /// In en, this message translates to:
  /// **'Find'**
  String get outlineFindInPage;

  /// No description provided for @outlinePinPage.
  ///
  /// In en, this message translates to:
  /// **'Pin page'**
  String get outlinePinPage;

  /// No description provided for @outlineUnpinPage.
  ///
  /// In en, this message translates to:
  /// **'Unpin page'**
  String get outlineUnpinPage;

  /// No description provided for @outlineSaveAsTemplate.
  ///
  /// In en, this message translates to:
  /// **'Save as template'**
  String get outlineSaveAsTemplate;

  /// No description provided for @outlineSavedAsTemplate.
  ///
  /// In en, this message translates to:
  /// **'Saved as template'**
  String get outlineSavedAsTemplate;

  /// No description provided for @outlineExportMarkdownFolder.
  ///
  /// In en, this message translates to:
  /// **'Export Markdown Folder'**
  String get outlineExportMarkdownFolder;

  /// No description provided for @outlineImportMarkdownFolder.
  ///
  /// In en, this message translates to:
  /// **'Import Markdown Folder'**
  String get outlineImportMarkdownFolder;

  /// No description provided for @outlineExportedMarkdown.
  ///
  /// In en, this message translates to:
  /// **'Markdown exported'**
  String get outlineExportedMarkdown;

  /// No description provided for @outlineExportedTreeSummary.
  ///
  /// In en, this message translates to:
  /// **'Exported {pages} pages & {blobs} assets'**
  String outlineExportedTreeSummary(int pages, int blobs);

  /// No description provided for @outlineImportedTreeSummary.
  ///
  /// In en, this message translates to:
  /// **'Imported {pages} pages'**
  String outlineImportedTreeSummary(int pages);

  /// No description provided for @outlineMoveToTrashTitle.
  ///
  /// In en, this message translates to:
  /// **'Move to trash?'**
  String get outlineMoveToTrashTitle;

  /// No description provided for @outlineMoveToTrashBody.
  ///
  /// In en, this message translates to:
  /// **'This page and its sub-pages will be moved to trash.'**
  String get outlineMoveToTrashBody;

  /// No description provided for @outlineDeletePermanentlyTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete permanently?'**
  String get outlineDeletePermanentlyTitle;

  /// No description provided for @outlineDeletePermanentlyBody.
  ///
  /// In en, this message translates to:
  /// **'This cannot be undone. This page and its sub-pages will be permanently deleted.'**
  String get outlineDeletePermanentlyBody;

  /// No description provided for @outlineDeletePermanently.
  ///
  /// In en, this message translates to:
  /// **'Delete permanently'**
  String get outlineDeletePermanently;

  /// No description provided for @outlineSaveFailedExportCancelled.
  ///
  /// In en, this message translates to:
  /// **'Save failed; export cancelled'**
  String get outlineSaveFailedExportCancelled;

  /// No description provided for @outlineSaveFailedImportCancelled.
  ///
  /// In en, this message translates to:
  /// **'Save failed; import cancelled'**
  String get outlineSaveFailedImportCancelled;

  /// No description provided for @outlineSaveFailedRetry.
  ///
  /// In en, this message translates to:
  /// **'Save failed, please retry'**
  String get outlineSaveFailedRetry;

  /// No description provided for @outlineCreateFirstPage.
  ///
  /// In en, this message translates to:
  /// **'Create first page'**
  String get outlineCreateFirstPage;

  /// No description provided for @outlineEmptyReadOnly.
  ///
  /// In en, this message translates to:
  /// **'No pages in this notebook.'**
  String get outlineEmptyReadOnly;

  /// No description provided for @outlineFindHint.
  ///
  /// In en, this message translates to:
  /// **'Find...'**
  String get outlineFindHint;

  /// No description provided for @outlineFindPrevious.
  ///
  /// In en, this message translates to:
  /// **'Previous match'**
  String get outlineFindPrevious;

  /// No description provided for @outlineFindNext.
  ///
  /// In en, this message translates to:
  /// **'Next match'**
  String get outlineFindNext;

  /// No description provided for @outlineReplaceHint.
  ///
  /// In en, this message translates to:
  /// **'Replace...'**
  String get outlineReplaceHint;

  /// No description provided for @outlineReplace.
  ///
  /// In en, this message translates to:
  /// **'Replace'**
  String get outlineReplace;

  /// No description provided for @outlineReplaceAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get outlineReplaceAll;

  /// No description provided for @outlineToggleReplace.
  ///
  /// In en, this message translates to:
  /// **'Toggle replace'**
  String get outlineToggleReplace;

  /// No description provided for @outlineAddIcon.
  ///
  /// In en, this message translates to:
  /// **'Add icon'**
  String get outlineAddIcon;

  /// No description provided for @outlineAddCover.
  ///
  /// In en, this message translates to:
  /// **'Add cover'**
  String get outlineAddCover;

  /// No description provided for @outlineApplyTemplate.
  ///
  /// In en, this message translates to:
  /// **'Template'**
  String get outlineApplyTemplate;

  /// No description provided for @outlineUntitledPage.
  ///
  /// In en, this message translates to:
  /// **'Untitled'**
  String get outlineUntitledPage;

  /// No description provided for @outlinePinnedBadge.
  ///
  /// In en, this message translates to:
  /// **'Pinned'**
  String get outlinePinnedBadge;

  /// No description provided for @outlineWordReadStats.
  ///
  /// In en, this message translates to:
  /// **'{words} words · {minutes} min read'**
  String outlineWordReadStats(int words, int minutes);

  /// No description provided for @outlineTemplateBadge.
  ///
  /// In en, this message translates to:
  /// **'Template'**
  String get outlineTemplateBadge;

  /// No description provided for @outlineChangeCover.
  ///
  /// In en, this message translates to:
  /// **'Change cover'**
  String get outlineChangeCover;

  /// No description provided for @outlineSubPages.
  ///
  /// In en, this message translates to:
  /// **'Sub-pages'**
  String get outlineSubPages;

  /// No description provided for @outlineNewSubPage.
  ///
  /// In en, this message translates to:
  /// **'New sub-page'**
  String get outlineNewSubPage;

  /// No description provided for @outlineSearchPagesHint.
  ///
  /// In en, this message translates to:
  /// **'Search pages...'**
  String get outlineSearchPagesHint;

  /// No description provided for @outlineNewPage.
  ///
  /// In en, this message translates to:
  /// **'New page'**
  String get outlineNewPage;

  /// No description provided for @outlineNoMatches.
  ///
  /// In en, this message translates to:
  /// **'No matching pages'**
  String get outlineNoMatches;

  /// No description provided for @outlineSectionPinned.
  ///
  /// In en, this message translates to:
  /// **'Pinned'**
  String get outlineSectionPinned;

  /// No description provided for @outlineSectionPages.
  ///
  /// In en, this message translates to:
  /// **'Documents'**
  String get outlineSectionPages;

  /// No description provided for @outlineSectionTemplates.
  ///
  /// In en, this message translates to:
  /// **'Templates ({count})'**
  String outlineSectionTemplates(int count);

  /// No description provided for @outlineSectionArchived.
  ///
  /// In en, this message translates to:
  /// **'Archived ({count})'**
  String outlineSectionArchived(int count);

  /// No description provided for @outlineSectionTrash.
  ///
  /// In en, this message translates to:
  /// **'Trash ({count})'**
  String outlineSectionTrash(int count);

  /// No description provided for @outlineUntitledTemplate.
  ///
  /// In en, this message translates to:
  /// **'Untitled template'**
  String get outlineUntitledTemplate;

  /// No description provided for @outlineUseTemplate.
  ///
  /// In en, this message translates to:
  /// **'Use template'**
  String get outlineUseTemplate;

  /// No description provided for @outlineChangeIcon.
  ///
  /// In en, this message translates to:
  /// **'Change icon'**
  String get outlineChangeIcon;

  /// No description provided for @outlineMoveTo.
  ///
  /// In en, this message translates to:
  /// **'Move to...'**
  String get outlineMoveTo;

  /// No description provided for @outlineDuplicatePage.
  ///
  /// In en, this message translates to:
  /// **'Duplicate'**
  String get outlineDuplicatePage;

  /// No description provided for @outlineArchive.
  ///
  /// In en, this message translates to:
  /// **'Archive'**
  String get outlineArchive;

  /// No description provided for @outlineUnarchive.
  ///
  /// In en, this message translates to:
  /// **'Unarchive'**
  String get outlineUnarchive;

  /// No description provided for @outlineTocEmptyHint.
  ///
  /// In en, this message translates to:
  /// **'Add headings to build an outline.'**
  String get outlineTocEmptyHint;

  /// No description provided for @outlineBacklinksEmptyHint.
  ///
  /// In en, this message translates to:
  /// **'No backlinks to this page yet.'**
  String get outlineBacklinksEmptyHint;

  /// No description provided for @outlineSlashText.
  ///
  /// In en, this message translates to:
  /// **'Text'**
  String get outlineSlashText;

  /// No description provided for @outlineSlashH1.
  ///
  /// In en, this message translates to:
  /// **'Heading 1'**
  String get outlineSlashH1;

  /// No description provided for @outlineSlashH2.
  ///
  /// In en, this message translates to:
  /// **'Heading 2'**
  String get outlineSlashH2;

  /// No description provided for @outlineSlashH3.
  ///
  /// In en, this message translates to:
  /// **'Heading 3'**
  String get outlineSlashH3;

  /// No description provided for @outlineSlashH4.
  ///
  /// In en, this message translates to:
  /// **'Heading 4'**
  String get outlineSlashH4;

  /// No description provided for @outlineSlashBulletList.
  ///
  /// In en, this message translates to:
  /// **'Bullet List'**
  String get outlineSlashBulletList;

  /// No description provided for @outlineSlashNumberedList.
  ///
  /// In en, this message translates to:
  /// **'Numbered List'**
  String get outlineSlashNumberedList;

  /// No description provided for @outlineSlashChecklist.
  ///
  /// In en, this message translates to:
  /// **'Checklist'**
  String get outlineSlashChecklist;

  /// No description provided for @outlineSlashToggle.
  ///
  /// In en, this message translates to:
  /// **'Toggle'**
  String get outlineSlashToggle;

  /// No description provided for @outlineSlashQuote.
  ///
  /// In en, this message translates to:
  /// **'Quote'**
  String get outlineSlashQuote;

  /// No description provided for @outlineSlashNoticeInfo.
  ///
  /// In en, this message translates to:
  /// **'Notice (Info)'**
  String get outlineSlashNoticeInfo;

  /// No description provided for @outlineSlashNoticeTip.
  ///
  /// In en, this message translates to:
  /// **'Notice (Tip)'**
  String get outlineSlashNoticeTip;

  /// No description provided for @outlineSlashNoticeWarning.
  ///
  /// In en, this message translates to:
  /// **'Notice (Warning)'**
  String get outlineSlashNoticeWarning;

  /// No description provided for @outlineSlashNoticeDanger.
  ///
  /// In en, this message translates to:
  /// **'Notice (Danger)'**
  String get outlineSlashNoticeDanger;

  /// No description provided for @outlineSlashCodeBlock.
  ///
  /// In en, this message translates to:
  /// **'Code Block'**
  String get outlineSlashCodeBlock;

  /// No description provided for @outlineSlashTable.
  ///
  /// In en, this message translates to:
  /// **'Table'**
  String get outlineSlashTable;

  /// No description provided for @outlineSlashMath.
  ///
  /// In en, this message translates to:
  /// **'Math Formula'**
  String get outlineSlashMath;

  /// No description provided for @outlineSlashDivider.
  ///
  /// In en, this message translates to:
  /// **'Divider'**
  String get outlineSlashDivider;

  /// No description provided for @outlineSlashToc.
  ///
  /// In en, this message translates to:
  /// **'Table of Contents'**
  String get outlineSlashToc;

  /// No description provided for @outlineSlashImage.
  ///
  /// In en, this message translates to:
  /// **'Image'**
  String get outlineSlashImage;

  /// No description provided for @outlineSlashAttachment.
  ///
  /// In en, this message translates to:
  /// **'File Attachment'**
  String get outlineSlashAttachment;

  /// No description provided for @outlineSlashSubPage.
  ///
  /// In en, this message translates to:
  /// **'New Sub-Page'**
  String get outlineSlashSubPage;

  /// No description provided for @outlineNoMatchingCommands.
  ///
  /// In en, this message translates to:
  /// **'No matching commands'**
  String get outlineNoMatchingCommands;

  /// No description provided for @outlineCreatePageQuoted.
  ///
  /// In en, this message translates to:
  /// **'Create \"{title}\"'**
  String outlineCreatePageQuoted(String title);

  /// No description provided for @outlineNewSubPageTitle.
  ///
  /// In en, this message translates to:
  /// **'New embedded sub-page'**
  String get outlineNewSubPageTitle;

  /// No description provided for @outlinePageTitleHint.
  ///
  /// In en, this message translates to:
  /// **'Page title'**
  String get outlinePageTitleHint;

  /// No description provided for @outlineInsertBlock.
  ///
  /// In en, this message translates to:
  /// **'Insert block (/)'**
  String get outlineInsertBlock;

  /// No description provided for @outlineBlockType.
  ///
  /// In en, this message translates to:
  /// **'Block type'**
  String get outlineBlockType;

  /// No description provided for @outlineBold.
  ///
  /// In en, this message translates to:
  /// **'Bold'**
  String get outlineBold;

  /// No description provided for @outlineItalic.
  ///
  /// In en, this message translates to:
  /// **'Italic'**
  String get outlineItalic;

  /// No description provided for @outlineStrikethrough.
  ///
  /// In en, this message translates to:
  /// **'Strikethrough'**
  String get outlineStrikethrough;

  /// No description provided for @outlineHighlight.
  ///
  /// In en, this message translates to:
  /// **'Highlight'**
  String get outlineHighlight;

  /// No description provided for @outlineInlineCode.
  ///
  /// In en, this message translates to:
  /// **'Inline code'**
  String get outlineInlineCode;

  /// No description provided for @outlineInlineMath.
  ///
  /// In en, this message translates to:
  /// **'Inline math'**
  String get outlineInlineMath;

  /// No description provided for @outlineInsertLink.
  ///
  /// In en, this message translates to:
  /// **'Insert link'**
  String get outlineInsertLink;

  /// No description provided for @outlineInsert.
  ///
  /// In en, this message translates to:
  /// **'Insert'**
  String get outlineInsert;

  /// No description provided for @outlineOutdent.
  ///
  /// In en, this message translates to:
  /// **'Outdent'**
  String get outlineOutdent;

  /// No description provided for @outlineIndent.
  ///
  /// In en, this message translates to:
  /// **'Indent'**
  String get outlineIndent;

  /// No description provided for @outlineChooseIcon.
  ///
  /// In en, this message translates to:
  /// **'Choose page icon'**
  String get outlineChooseIcon;

  /// No description provided for @outlineRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get outlineRemove;

  /// No description provided for @outlinePageCover.
  ///
  /// In en, this message translates to:
  /// **'Page cover'**
  String get outlinePageCover;

  /// No description provided for @outlineRemoveCover.
  ///
  /// In en, this message translates to:
  /// **'Remove cover'**
  String get outlineRemoveCover;

  /// No description provided for @outlineGradients.
  ///
  /// In en, this message translates to:
  /// **'Gradients'**
  String get outlineGradients;

  /// No description provided for @outlineColors.
  ///
  /// In en, this message translates to:
  /// **'Colors'**
  String get outlineColors;

  /// No description provided for @outlineChooseLocalImage.
  ///
  /// In en, this message translates to:
  /// **'Choose local image'**
  String get outlineChooseLocalImage;

  /// No description provided for @outlineNewFromTemplate.
  ///
  /// In en, this message translates to:
  /// **'New page from template'**
  String get outlineNewFromTemplate;

  /// No description provided for @outlineTopLevelRoot.
  ///
  /// In en, this message translates to:
  /// **'Top level (root)'**
  String get outlineTopLevelRoot;

  /// No description provided for @outlineBlockActions.
  ///
  /// In en, this message translates to:
  /// **'Block actions'**
  String get outlineBlockActions;

  /// No description provided for @outlineInsertBelow.
  ///
  /// In en, this message translates to:
  /// **'Insert below'**
  String get outlineInsertBelow;

  /// No description provided for @outlineDuplicateBlock.
  ///
  /// In en, this message translates to:
  /// **'Duplicate'**
  String get outlineDuplicateBlock;

  /// No description provided for @outlineTurnInto.
  ///
  /// In en, this message translates to:
  /// **'Turn into {kind}'**
  String outlineTurnInto(String kind);

  /// No description provided for @outlineMoveUp.
  ///
  /// In en, this message translates to:
  /// **'Move up'**
  String get outlineMoveUp;

  /// No description provided for @outlineMoveDown.
  ///
  /// In en, this message translates to:
  /// **'Move down'**
  String get outlineMoveDown;

  /// No description provided for @outlineDeleteBlock.
  ///
  /// In en, this message translates to:
  /// **'Delete block'**
  String get outlineDeleteBlock;

  /// No description provided for @outlinePlaceholderRoot.
  ///
  /// In en, this message translates to:
  /// **'Type / for commands or write Markdown...'**
  String get outlinePlaceholderRoot;

  /// No description provided for @outlineHeadingPlaceholder.
  ///
  /// In en, this message translates to:
  /// **'Heading {level}'**
  String outlineHeadingPlaceholder(int level);

  /// No description provided for @outlineNoticeContentHint.
  ///
  /// In en, this message translates to:
  /// **'Notice content...'**
  String get outlineNoticeContentHint;

  /// No description provided for @outlineToggleTitleHint.
  ///
  /// In en, this message translates to:
  /// **'Toggle heading...'**
  String get outlineToggleTitleHint;

  /// No description provided for @outlineToggleBodyHint.
  ///
  /// In en, this message translates to:
  /// **'Details...'**
  String get outlineToggleBodyHint;

  /// No description provided for @outlineMathTapToEdit.
  ///
  /// In en, this message translates to:
  /// **'Tap to edit LaTeX formula'**
  String get outlineMathTapToEdit;

  /// No description provided for @outlineImageCaptionHint.
  ///
  /// In en, this message translates to:
  /// **'Add caption...'**
  String get outlineImageCaptionHint;

  /// No description provided for @outlineImageWidth.
  ///
  /// In en, this message translates to:
  /// **'Image width'**
  String get outlineImageWidth;

  /// No description provided for @outlineImageWidthCompact.
  ///
  /// In en, this message translates to:
  /// **'Compact (45%)'**
  String get outlineImageWidthCompact;

  /// No description provided for @outlineImageWidthMedium.
  ///
  /// In en, this message translates to:
  /// **'Medium (75%)'**
  String get outlineImageWidthMedium;

  /// No description provided for @outlineImageWidthFull.
  ///
  /// In en, this message translates to:
  /// **'Full (100%)'**
  String get outlineImageWidthFull;

  /// No description provided for @outlineAttachmentDefault.
  ///
  /// In en, this message translates to:
  /// **'Attachment'**
  String get outlineAttachmentDefault;

  /// No description provided for @outlineCodeCopied.
  ///
  /// In en, this message translates to:
  /// **'Code copied'**
  String get outlineCodeCopied;

  /// No description provided for @outlineCodePlainText.
  ///
  /// In en, this message translates to:
  /// **'plain text'**
  String get outlineCodePlainText;

  /// No description provided for @outlineCodeWrapLines.
  ///
  /// In en, this message translates to:
  /// **'Wrap lines'**
  String get outlineCodeWrapLines;

  /// No description provided for @outlineCodeNoWrap.
  ///
  /// In en, this message translates to:
  /// **'No wrap'**
  String get outlineCodeNoWrap;

  /// No description provided for @outlineCodeCopy.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get outlineCodeCopy;

  /// No description provided for @outlineCodeHint.
  ///
  /// In en, this message translates to:
  /// **'// Code...'**
  String get outlineCodeHint;

  /// No description provided for @outlineTableAddRow.
  ///
  /// In en, this message translates to:
  /// **'Row'**
  String get outlineTableAddRow;

  /// No description provided for @outlineTableAddColumn.
  ///
  /// In en, this message translates to:
  /// **'Column'**
  String get outlineTableAddColumn;

  /// No description provided for @outlineTableColDefault.
  ///
  /// In en, this message translates to:
  /// **'Column {index}'**
  String outlineTableColDefault(int index);

  /// No description provided for @outlineTableRemoveRow.
  ///
  /// In en, this message translates to:
  /// **'Remove row'**
  String get outlineTableRemoveRow;

  /// No description provided for @outlineTableRemoveColumn.
  ///
  /// In en, this message translates to:
  /// **'Remove column'**
  String get outlineTableRemoveColumn;

  /// No description provided for @outlineTableCycleAlign.
  ///
  /// In en, this message translates to:
  /// **'Change column alignment'**
  String get outlineTableCycleAlign;

  /// No description provided for @outlineDragHandle.
  ///
  /// In en, this message translates to:
  /// **'Drag to reorder block'**
  String get outlineDragHandle;

  /// No description provided for @outlineInlineTocTitle.
  ///
  /// In en, this message translates to:
  /// **'Table of Contents'**
  String get outlineInlineTocTitle;

  /// No description provided for @outlineInlineTocEmpty.
  ///
  /// In en, this message translates to:
  /// **'No headings yet.'**
  String get outlineInlineTocEmpty;

  /// No description provided for @outlineQuoteHint.
  ///
  /// In en, this message translates to:
  /// **'Quote...'**
  String get outlineQuoteHint;

  /// No description provided for @outlineListHint.
  ///
  /// In en, this message translates to:
  /// **'List item...'**
  String get outlineListHint;

  /// No description provided for @outlinePageLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Unable to open page'**
  String get outlinePageLoadFailed;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
