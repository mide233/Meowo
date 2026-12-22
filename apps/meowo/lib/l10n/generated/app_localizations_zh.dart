// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get appTitle => '喵记';

  @override
  String get appTagline => '本地优先的手写与阅读笔记';

  @override
  String get library => '资料库';

  @override
  String get settings => '设置';

  @override
  String get cancel => '取消';

  @override
  String get confirm => '确定';

  @override
  String get save => '保存';

  @override
  String get done => '完成';

  @override
  String get close => '关闭';

  @override
  String get delete => '删除';

  @override
  String get more => '更多';

  @override
  String get rename => '重命名';

  @override
  String get create => '创建';

  @override
  String get move => '移动';

  @override
  String get open => '打开';

  @override
  String get export => '导出';

  @override
  String get retry => '重试';

  @override
  String get reset => '重置';

  @override
  String get apply => '应用';

  @override
  String get back => '返回';

  @override
  String get untitled => '未命名';

  @override
  String get allDocuments => '全部';

  @override
  String get favorites => '收藏';

  @override
  String get trash => '回收站';

  @override
  String get allFolders => '全部文件夹';

  @override
  String get folders => '文件夹';

  @override
  String get newFolder => '新建文件夹';

  @override
  String get folderName => '文件夹名称';

  @override
  String get renameFolder => '重命名文件夹';

  @override
  String get deleteFolder => '删除文件夹';

  @override
  String get deleteFolderBody => '该文件夹中的文档会移到“未分类”，子文件夹会提升到上一级。';

  @override
  String get folderDepthLimit => '文件夹最多嵌套三级。';

  @override
  String get noDocuments => '这里还没有文档';

  @override
  String get noDocumentsBody => '创建一篇笔记，或导入 PDF、EPUB、Markdown 文件开始使用。';

  @override
  String get noSearchResults => '没有匹配的文档';

  @override
  String get noSearchResultsBody => '试试其他标题或关键词。';

  @override
  String get noTrash => '回收站是空的';

  @override
  String get noTrashBody => '删除的文档会出现在这里。';

  @override
  String get newDocument => '添加';

  @override
  String get newPaged => '新建书页笔记';

  @override
  String get newInfinite => '新建无极画布';

  @override
  String get importPdf => '导入 PDF';

  @override
  String get importEpub => '导入 EPUB';

  @override
  String get importMarkdown => '导入 Markdown';

  @override
  String get importMeowo => '导入 .meowo 笔记包';

  @override
  String get searchHint => '搜索文档';

  @override
  String get sortBy => '排序';

  @override
  String get sortUpdated => '最近修改';

  @override
  String get sortCreated => '最近创建';

  @override
  String get sortTitle => '标题 A–Z';

  @override
  String get select => '多选';

  @override
  String get selectAll => '全选';

  @override
  String get clearSelection => '取消';

  @override
  String selectedCount(Object n) {
    return '已选 $n 项';
  }

  @override
  String docCount(Object n) {
    return '$n 个文档';
  }

  @override
  String get moveToFolder => '移动到文件夹';

  @override
  String get unclassified => '未分类';

  @override
  String get moveHere => '移动到这里';

  @override
  String get moveToTrash => '移到回收站';

  @override
  String moveToTrashBody(Object n) {
    return '将 $n 个文档移到回收站。';
  }

  @override
  String get restore => '恢复';

  @override
  String get deleteForever => '永久删除';

  @override
  String get deleteForeverBody => '此操作不可撤销。';

  @override
  String get emptyTrash => '清空回收站';

  @override
  String emptyTrashBody(Object n) {
    return '永久删除这 $n 个文档？';
  }

  @override
  String get favorite => '收藏';

  @override
  String get unfavorite => '取消收藏';

  @override
  String get exportSnapshot => '导出 .meowo 副本';

  @override
  String get kindPaged => '笔记';

  @override
  String get kindInfinite => '无限画布';

  @override
  String get kindBook => '书籍';

  @override
  String get viewGrid => '网格视图';

  @override
  String get viewList => '列表视图';

  @override
  String get epubTypography => '排版与主题';

  @override
  String pageCount(Object n) {
    return '$n 页';
  }

  @override
  String importingTitle(Object label) {
    return '正在导入 $label…';
  }

  @override
  String get importPhaseReading => '正在读取文件';

  @override
  String get importPhaseRendering => '正在渲染页面';

  @override
  String get importPhaseSaving => '正在保存页面';

  @override
  String get importPhaseDone => '完成';

  @override
  String get importKeepOpen => '导入在后台进行，请保持应用打开。';

  @override
  String importPagesProgress(Object completed, Object total) {
    return '$completed / $total';
  }

  @override
  String get importManyPagesTitle => '书籍页数较多';

  @override
  String importManyPagesBody(Object pageCount) {
    return '这本书有 $pageCount 页，导入可能需要一些时间并占用较多存储空间。';
  }

  @override
  String get importContinue => '继续导入';

  @override
  String get passwordTitle => '需要密码';

  @override
  String get passwordHint => '输入 PDF 密码';

  @override
  String get passwordInvalid => '密码不正确，请重试。';

  @override
  String get paperPreset => '纸张';

  @override
  String get paperLandscape => '横向';

  @override
  String get paperBackground => '背景';

  @override
  String get bgBlank => '空白';

  @override
  String get bgRuled => '横线';

  @override
  String get bgGrid => '方格';

  @override
  String get bgDotted => '点阵';

  @override
  String get titleLabel => '标题';

  @override
  String get newPagedTitle => '新建书页笔记';

  @override
  String get newInfiniteTitle => '新建无极画布';

  @override
  String get documentTitleDefaultPaged => '未命名笔记';

  @override
  String get documentTitleDefaultInfinite => '未命名画布';

  @override
  String get renameDocument => '重命名文档';

  @override
  String get settingsLanguage => '语言';

  @override
  String get languageSystem => '跟随系统';

  @override
  String get languageChinese => '简体中文';

  @override
  String get languageEnglish => 'English';

  @override
  String get settingsTheme => '主题';

  @override
  String get themeSystem => '跟随系统';

  @override
  String get themeLight => '浅色';

  @override
  String get themeDark => '深色';

  @override
  String get settingsStorage => '资料库位置';

  @override
  String get settingsVersion => '版本';

  @override
  String get readOnlyBanner => '已在另一个窗口中只读打开';

  @override
  String legacyBackupNotice(Object path) {
    return '旧版资料库已归档到 $path，并已创建新资料库。';
  }

  @override
  String get backToLibrary => '资料库';

  @override
  String get saveSaved => '已保存';

  @override
  String get saveSaving => '保存中…';

  @override
  String get saveFailed => '保存失败';

  @override
  String get saveFailedBody => '修改仍保留在内存中，请在关闭前重试保存。';

  @override
  String get undo => '撤销';

  @override
  String get redo => '重做';

  @override
  String get exportMeowo => '导出 .meowo 副本';

  @override
  String get exportPng => '导出当前页 PNG';

  @override
  String get exportPdf => '导出 PDF';

  @override
  String get attachments => '附件';

  @override
  String get pressureCurve => '压感曲线';

  @override
  String get layers => '图层';

  @override
  String get toolPen => '笔';

  @override
  String get toolHighlighter => '荧光笔';

  @override
  String get toolEraser => '橡皮';

  @override
  String get toolSelect => '选择';

  @override
  String get toolHand => '移动';

  @override
  String get penColor => '笔迹颜色';

  @override
  String get strokeWidth => '粗细';

  @override
  String get brushPresets => '笔刷预设';

  @override
  String get brushPresetFine => '细';

  @override
  String get brushPresetStandard => '标准';

  @override
  String get brushPresetBold => '粗';

  @override
  String get brushPresetHighlighter => '荧光笔';

  @override
  String get recentColors => '最近颜色';

  @override
  String get eraserPixel => '像素擦除';

  @override
  String get eraserStroke => '整笔擦除';

  @override
  String get eraserScopeLayer => '仅当前图层';

  @override
  String get eraserScopeAll => '所有可见图层';

  @override
  String get insertMenu => '插入';

  @override
  String get insertText => '文本框';

  @override
  String get insertImage => '图片';

  @override
  String get insertAttachment => '附件';

  @override
  String get insertBody => '页面正文';

  @override
  String get bodyOnlyPaged => '页面正文仅适用于书页文档。';

  @override
  String get selectRect => '矩形选择';

  @override
  String get selectLasso => '自由套索';

  @override
  String get edit => '编辑';

  @override
  String get copy => '复制';

  @override
  String get paste => '粘贴';

  @override
  String get attachmentOpen => '用系统应用打开';

  @override
  String get attachmentOpenUnsupported => '当前平台暂不支持用其他应用打开附件。';

  @override
  String get attachmentsEmpty => '暂无附件';

  @override
  String get attachmentsEmptyBody => '添加任意文件并保存在文档内。';

  @override
  String get attachmentAdd => '添加附件';

  @override
  String get attachmentReferenced => '使用中';

  @override
  String get attachmentUnreferenced => '未引用';

  @override
  String attachmentRefPage(Object page) {
    return '第 $page 页';
  }

  @override
  String get attachmentDeleteBlocked => '该附件仍被画布或文本引用。';

  @override
  String layerDefault(Object n) {
    return '图层 $n';
  }

  @override
  String get layerAdd => '新建图层';

  @override
  String get layerDelete => '删除图层';

  @override
  String get layerRename => '重命名图层';

  @override
  String get layerNameHint => '图层名称';

  @override
  String get layerMoveUp => '上移图层';

  @override
  String get layerMoveDown => '下移图层';

  @override
  String get layerOpacity => '不透明度';

  @override
  String get layerLocked => '已锁定';

  @override
  String get layerHidden => '已隐藏';

  @override
  String get layerLimit => '每页最多 5 个图层。';

  @override
  String get layerMinimum => '每页至少保留一个图层。';

  @override
  String get activeLayerLocked => '当前图层已锁定。';

  @override
  String get activeLayerHidden => '当前图层已隐藏。';

  @override
  String pageIndicator(Object current, Object total) {
    return '第 $current / $total 页';
  }

  @override
  String get previousPage => '上一页';

  @override
  String get nextPage => '下一页';

  @override
  String get pageOverview => '页面';

  @override
  String get addPage => '插入一页';

  @override
  String get duplicatePage => '复制当前页';

  @override
  String get deletePage => '删除当前页';

  @override
  String get deletePageBody => '删除此页及其内容？';

  @override
  String get pageMinimum => '文档至少保留一页。';

  @override
  String get pageLimit => '书页文档最多 500 页。';

  @override
  String get bookSourceImmutable => '书籍源页的结构只读：可以在源页上批注，但不能修改、删除或重排源页。';

  @override
  String get notePageLabel => '笔记';

  @override
  String get sourcePageLabel => '源页';

  @override
  String get bookSourceHint => '源页正文与结构只读；可直接在源页批注（手写、高亮、元素），插入笔记页可编辑正文。';

  @override
  String get infiniteCanvasLabel => '无极画布';

  @override
  String get resetOrigin => '回到原点';

  @override
  String get fitContent => '适应内容';

  @override
  String get fitTextBox => '适应文本框';

  @override
  String get fitPage => '适应页面';

  @override
  String get zoom => '缩放';

  @override
  String get emptyCanvasNotice => '画布暂无可适应内容';

  @override
  String get textEditorAddTitle => '插入文本框';

  @override
  String get textEditorEditTitle => '编辑文本';

  @override
  String get bodyEditorAddTitle => '添加页面正文';

  @override
  String get bodyEditorEditTitle => '编辑页面正文';

  @override
  String get markdownSource => 'Markdown 源码';

  @override
  String get markdownPreview => '预览';

  @override
  String get markdownHint => '输入 Markdown…';

  @override
  String get bodyNoBookSource => '书籍源页不能添加页面正文。';

  @override
  String get imageEditTitle => '编辑图片';

  @override
  String get cropLeft => '左';

  @override
  String get cropRight => '右';

  @override
  String get cropTop => '上';

  @override
  String get cropBottom => '下';

  @override
  String get rotateLeft => '向左旋转';

  @override
  String get rotateRight => '向右旋转';

  @override
  String get flipHorizontal => '水平翻转';

  @override
  String get flipVertical => '垂直翻转';

  @override
  String get imageUnavailable => '图片不可用';

  @override
  String get imageLoadFailed => '无法加载图片';

  @override
  String get pressureCurveTitlePen => '笔压感曲线';

  @override
  String get pressureCurveTitleHighlighter => '荧光笔压感曲线';

  @override
  String get pressureCurveBody => '拖动控制点，调整压力对笔画粗细的影响。';

  @override
  String get exportPdfTitle => '导出 PDF';

  @override
  String get exportPdfRangeBody => '选择导出的页面，页码按当前文档顺序。';

  @override
  String exportAllPages(Object n) {
    return '全部（$n 页）';
  }

  @override
  String exportCurrentPage(Object n) {
    return '当前页（$n）';
  }

  @override
  String get exportCustomRange => '自定义范围';

  @override
  String get exportRangeHint => '例如 1-3, 5, 8-9';

  @override
  String get exportRangeEmpty => '请输入页面范围。';

  @override
  String exportRangeToken(Object token) {
    return '无法识别页面范围：$token';
  }

  @override
  String exportRangeStartEnd(Object token) {
    return '范围起点大于终点：$token';
  }

  @override
  String exportRangeOutOfBounds(Object page, Object total) {
    return '页码超出范围：$page（共 $total 页）。';
  }

  @override
  String get exportRangeStartAtOne => '页码从 1 开始。';

  @override
  String get exportRangeEmptyItem => '页面范围包含空项。';

  @override
  String get exportRangeNoPages => '请选择至少一页。';

  @override
  String get exportRangeNoExportPages => '文档没有可导出的页面。';

  @override
  String get exportButton => '导出';

  @override
  String get exportOverwriteTitle => '文件已存在';

  @override
  String exportOverwriteBody(Object path) {
    return '目标位置已有同名文件：\n$path\n\n是否覆盖？';
  }

  @override
  String get replace => '覆盖';

  @override
  String get exportPdfProgressTitle => '正在导出 PDF';

  @override
  String get exportPdfPhasePreparing => '正在渲染文字、图片与附件图标…';

  @override
  String get exportPdfPhaseExporting => '正在写入矢量页面…';

  @override
  String get exportPdfPhaseSaving => '正在保存 PDF…';

  @override
  String get exportPdfPhaseCancelling => '正在取消…';

  @override
  String get exportPdfPhaseDone => '正在完成…';

  @override
  String get exportCancel => '取消';

  @override
  String get exportCancelling => '正在取消…';

  @override
  String get exportCancelled => '已取消导出';

  @override
  String exportPagesProgress(Object completed, Object total) {
    return '$completed / $total 页';
  }

  @override
  String get exportPdfSuccessTitle => 'PDF 导出完成';

  @override
  String get exportSavedAt => '保存位置';

  @override
  String exportedPagesRange(Object ranges) {
    return '已导出页面：$ranges';
  }

  @override
  String exportFallbackTitle(Object count) {
    return 'PNG 回退页面（$count）';
  }

  @override
  String exportFallbackPage(Object page, Object reason) {
    return '第 $page 页 · $reason';
  }

  @override
  String exportWarningsTitle(Object count) {
    return '警告（$count）';
  }

  @override
  String get pdfExportEstimateTitle => '导出可能较慢或较大';

  @override
  String pdfExportEstimateBody(Object size, Object time) {
    return '预计文件约 $size，预计耗时约 $time。\n\n这是估算值；仍可继续导出。';
  }

  @override
  String get pdfExportContinue => '继续导出';

  @override
  String durationSeconds(Object seconds) {
    return '$seconds 秒';
  }

  @override
  String durationMinutes(Object minutes) {
    return '$minutes 分钟';
  }

  @override
  String get fallbackMissingSource => '没有可用的原始 PDF';

  @override
  String get fallbackEpub => 'EPUB 固定页使用 PNG 快照';

  @override
  String get fallbackEncrypted => '加密 PDF 使用 PNG 页面';

  @override
  String get fallbackNotPdf => '书籍源不是 PDF';

  @override
  String get fallbackPageOutOfRange => '源页面索引超出 PDF 页数';

  @override
  String get fallbackMissingIndex => '页面缺少源 PDF 索引';

  @override
  String get fallbackLargeSource => 'PDF 超过 128 MiB，使用 PNG 页面';

  @override
  String get fallbackStreamFailed => '原始 PDF 读取失败';

  @override
  String get fallbackVectorFailed => '矢量渲染失败';

  @override
  String get fallbackMissingBitmap => '缺少 PNG 页面快照';

  @override
  String get fallbackUnknown => '未知原因';

  @override
  String get exportPngInfinite => '已导出 PNG（按内容裁切）';

  @override
  String get exportPngPage => '已导出 PNG';

  @override
  String exportMeowoSuccess(Object path) {
    return '已导出到 $path';
  }

  @override
  String exportFailed(Object error) {
    return '导出失败：$error';
  }

  @override
  String exportPngFailed(Object error) {
    return 'PNG 导出失败：$error';
  }

  @override
  String exportPdfFailed(Object error) {
    return 'PDF 导出失败：$error';
  }

  @override
  String saveFailedMessage(Object error) {
    return '保存失败：$error';
  }

  @override
  String openAttachmentFailed(Object error) {
    return '打开附件失败：$error';
  }

  @override
  String importFailed(Object error) {
    return '导入失败：$error';
  }

  @override
  String operationFailed(Object error) {
    return '操作失败：$error';
  }

  @override
  String get copyDetails => '复制详情';

  @override
  String get startupErrorTitle => 'Meowo 无法启动';

  @override
  String get startupErrorBody => '资料库无法打开。请检查以下详情，然后重新启动应用。';

  @override
  String get errorWorkspaceReadOnly => '资料库已在另一个窗口中只读打开。';

  @override
  String get errorBookPasswordRequired => '此书籍已加密，请输入密码后导入。';

  @override
  String get errorBookPasswordInvalid => '密码不正确。';

  @override
  String get errorAssetTooLarge => '文件超过 512 MiB 的附件上限。';

  @override
  String get errorAssetInUse => '该资源仍被引用。';

  @override
  String get errorAssetProtected => '书籍内部资源不能删除。';

  @override
  String get errorTargetExists => '同名文件已存在。';

  @override
  String get errorWorkspaceFormatUnsupported => '资料库使用旧版或不支持的格式。';

  @override
  String get errorBookOpenFailed => '无法打开此书籍。';

  @override
  String get errorImportFailed => '无法导入此文件。';

  @override
  String get errorVectorUnavailable => '该书籍不支持矢量页面。';

  @override
  String get errorDocumentNotFound => '找不到文档。';

  @override
  String get errorLegacyDocument => '此文档使用旧版格式。';

  @override
  String get errorOutOfMemory => '操作内存不足。';

  @override
  String get errorGeneric => '发生未知错误。';

  @override
  String get libraryTab => '资料库';

  @override
  String get closeTab => '关闭标签页';

  @override
  String get pagePickerTitle => '页面';

  @override
  String get addNotePage => '插入笔记页';

  @override
  String get addNotePageSubtitle => '在当前页后插入可编辑页面。';

  @override
  String get readOnlySessionTitle => '只读模式';

  @override
  String get readOnlySessionBody => '另一个 Meowo 窗口正在使用此资料库。你可以浏览和导出，但无法编辑。';

  @override
  String get pageTextOverflowHint => '文本超出文本框';

  @override
  String get errorFileNotFound => '找不到文件。';

  @override
  String get errorStorage => '存储操作失败。';

  @override
  String get errorInvalidRequest => '请求参数无效。';

  @override
  String get errorPageLoadFailed => '无法加载此页面。';

  @override
  String get errorFolderNotFound => '找不到文件夹。';

  @override
  String get errorTargetDirectoryMissing => '目标文件夹不存在。';

  @override
  String get errorWorkspaceUnavailable => '资料库不可用。';

  @override
  String get errorAssetNotFound => '找不到附件资源。';

  @override
  String get errorImportInProgress => '已有导入任务正在进行。';

  @override
  String get errorPdfExportFailed => 'PDF 导出失败。';

  @override
  String get layerHide => '隐藏图层';

  @override
  String get layerShow => '显示图层';

  @override
  String get layerLock => '锁定图层';

  @override
  String get layerUnlock => '解锁图层';

  @override
  String get importFile => '导入';

  @override
  String get colorBlack => '黑色';

  @override
  String get colorRed => '红色';

  @override
  String get colorOrange => '橙色';

  @override
  String get colorGreen => '绿色';

  @override
  String get colorBlue => '蓝色';

  @override
  String get colorPurple => '紫色';

  @override
  String get colorYellow => '黄色';

  @override
  String get colorGray => '灰色';

  @override
  String get colorCoral => '珊瑚色';

  @override
  String get colorCyan => '青色';

  @override
  String get colorMint => '薄荷绿';

  @override
  String get colorLavender => '薰衣草紫';

  @override
  String get colorPeach => '蜜桃色';

  @override
  String get titleRequired => '标题不能为空。';

  @override
  String get folderNameRequired => '请输入文件夹名称。';

  @override
  String exportWarningMissingOverlay(Object page) {
    return '第 $page 页缺少渲染叠加层图片';
  }

  @override
  String exportWarningOverlayEmbedFailed(Object detail, Object page) {
    return '第 $page 页文字/图片叠加层无法嵌入（$detail）';
  }

  @override
  String exportWarningBitmapEmbedFailed(Object detail, Object page) {
    return '第 $page 页 PNG 回退位图无法嵌入（$detail）';
  }

  @override
  String exportWarningMissingBitmap(Object page) {
    return '第 $page 页缺少 PNG 回退位图';
  }

  @override
  String get canvasLabel => '绘图画布';

  @override
  String get oneDocument => '1 个文档';

  @override
  String get onePage => '1 页';

  @override
  String get errorFilePickFailed => '无法选择文件。';

  @override
  String get errorSafBusy => '另一个保存对话框已打开，请先完成或取消。';

  @override
  String get errorExportCreateFailed => '无法创建导出文件。';

  @override
  String get errorExportCopyFailed => '无法将导出文件复制到所选位置。';

  @override
  String get errorExportCopyCancelled => '复制导出文件时已取消。';

  @override
  String get toolTextSelect => '文本选择';

  @override
  String get sortRecentlyOpened => '最近打开';

  @override
  String readingProgressFormat(Object page, Object total) {
    return '第 $page / $total 页';
  }

  @override
  String get continueReading => '继续阅读';

  @override
  String get errorSourceOpenFailed => '无法打开原始书籍源文件。';

  @override
  String get errorSourceUnavailable => '原始书籍源文件不可用。';

  @override
  String get errorBookmarkLimitReached => '最多可添加 40 个书签。';

  @override
  String get errorInvalidBookmarkLabel => '书签名称最多 40 个字符且不超过 120 字节。';

  @override
  String get errorBookmarkNotFound => '找不到该书签。';

  @override
  String get errorTextLayerTooLarge => '此页文本层过大，无法显示。';

  @override
  String get errorPageReaderFailed => '无法读取此页文本层。';

  @override
  String get readerSearch => '书内搜索';

  @override
  String get readerOutline => '目录';

  @override
  String get readerBookmarkAdd => '添加书签';

  @override
  String get readerBookmarkRemove => '移除书签';

  @override
  String get readerBookmarkAdded => '已添加书签';

  @override
  String get readerBookmarkRemoved => '已移除书签';

  @override
  String get readerBookmarks => '书签';

  @override
  String get readerPageText => '页面文本';

  @override
  String get readerAnnotate => '批注';

  @override
  String get readerTools => '工具';

  @override
  String get readingMode => '阅读模式';

  @override
  String get readerSelectText => '选择文本';

  @override
  String get readerHand => '手势翻页';

  @override
  String get readerLayoutScroll => '连续滚动';

  @override
  String get readerLayoutPaged => '分页阅读';

  @override
  String get searchInBookTitle => '书内搜索';

  @override
  String get searchFieldHint => '搜索本书内容';

  @override
  String get searchPrompt => '输入关键词搜索本书内容。';

  @override
  String get searchLoading => '正在搜索…';

  @override
  String get searchNoResults => '没有找到匹配内容';

  @override
  String get searchNoResultsBody => '换个关键词试试。';

  @override
  String searchResultsCount(Object n) {
    return '$n 处匹配';
  }

  @override
  String get searchTruncated => '仅显示前 200 个匹配项。';

  @override
  String get searchTextOnlyNotice => '匹配来自已保存的页面文本，此书不支持页内高亮。';

  @override
  String get searchUnavailable => '此书不支持文本搜索';

  @override
  String get searchUnavailableBody => '此书没有可提取的文本层，或使用图片页面。暂不支持 OCR。';

  @override
  String searchMatchPosition(Object current, Object total) {
    return '第 $current / $total 个';
  }

  @override
  String get previousMatch => '上一个匹配';

  @override
  String get nextMatch => '下一个匹配';

  @override
  String get searchClear => '清除搜索';

  @override
  String get outlineEmpty => '暂无目录';

  @override
  String get outlineEmptyBody => '此书籍没有目录信息。';

  @override
  String get readerUnavailableTitle => '阅读工具不可用';

  @override
  String get readerUnavailableBody => '此书没有可搜索的文本层或目录。图片页面与受保护书籍不会进行 OCR。';

  @override
  String get pageTextEmpty => '此页没有可提取的文本';

  @override
  String get pageTextEmptyBody => '源文件可能是图片或没有文本层，暂不支持 OCR。';

  @override
  String get copyAll => '复制全部';

  @override
  String get copyBookmarksMarkdown => '复制为 Markdown';

  @override
  String get exportMarkdown => '导出 Markdown 笔记';

  @override
  String get copied => '已复制';

  @override
  String get copyFailed => '复制失败';

  @override
  String get externalLinkTitle => '外部链接';

  @override
  String get externalLinkBody => '此链接指向书籍外部，不会自动打开。如需访问，请复制地址后自行打开。';

  @override
  String get bookmarkLabelTitle => '书签名称';

  @override
  String get bookmarkLabelHint => '可选名称';

  @override
  String get bookmarksEmpty => '还没有书签';

  @override
  String get bookmarksEmptyBody => '为页面添加书签，方便快速返回。';

  @override
  String get bookmarkEditLabel => '编辑书签名称';

  @override
  String get jumpToPage => '跳转页码';

  @override
  String jumpToPageHint(Object total) {
    return '页码 1–$total';
  }

  @override
  String get go => '跳转';

  @override
  String pageJumpInvalid(Object total) {
    return '请输入 1 到 $total 之间的页码。';
  }

  @override
  String get filterAllPages => '全部';

  @override
  String get filterNotePages => '笔记';

  @override
  String get filterAnnotated => '有批注';

  @override
  String get filterBookmarked => '有书签';

  @override
  String get filterEmptyNotes => '没有笔记页';

  @override
  String get filterEmptyAnnotated => '没有批注页面';

  @override
  String get filterEmptyBookmarked => '没有书签页面';

  @override
  String annotationsCount(Object n) {
    return '$n 处批注';
  }

  @override
  String pageTileSemantic(int page, int total, String annotations) {
    return '第 $page / $total 页，$annotations';
  }

  @override
  String get bookmarkMarker => '已加书签';

  @override
  String get pageReorderFailed => '无法移动此页。';

  @override
  String get pageActions => '页面操作';

  @override
  String get insertNotePageBody => '选择插入可编辑笔记页的位置。';

  @override
  String get insertAfterCurrent => '在当前页后';

  @override
  String get insertAtEnd => '在文档末尾';

  @override
  String get insertPageFailed => '无法插入页面。';

  @override
  String get moveToEnd => '移到末尾';

  @override
  String get readerMenu => '阅读工具';

  @override
  String get oneSearchMatch => '1 处匹配';

  @override
  String get oneAnnotation => '1 处批注';

  @override
  String get errorOutlineLoadFailed => '无法加载书籍目录。';

  @override
  String get toolShape => '形状';

  @override
  String get shapeKind => '形状类型';

  @override
  String get shapeLine => '直线';

  @override
  String get shapeArrow => '箭头';

  @override
  String get shapeRectangle => '矩形';

  @override
  String get shapeEllipse => '椭圆';

  @override
  String get textStyle => '文本样式';

  @override
  String get bodyTextStyle => '页面正文样式';

  @override
  String get fontSize => '字号';

  @override
  String get lineHeight => '行高';

  @override
  String get textColor => '文字颜色';

  @override
  String get textOpacity => '文字透明度';

  @override
  String get textAlignLeft => '左对齐';

  @override
  String get textAlignCenter => '居中对齐';

  @override
  String get textAlignRight => '右对齐';

  @override
  String get additiveSelection => '添加到选择';

  @override
  String get arrangeSelection => '排列';

  @override
  String get alignLeft => '左对齐';

  @override
  String get alignHorizontalCenter => '水平居中';

  @override
  String get alignRight => '右对齐';

  @override
  String get alignTop => '顶部对齐';

  @override
  String get alignVerticalCenter => '垂直居中';

  @override
  String get alignBottom => '底部对齐';

  @override
  String get distributeHorizontally => '水平均匀分布';

  @override
  String get distributeVertically => '垂直均匀分布';

  @override
  String get bringToFront => '置于顶层';

  @override
  String get sendToBack => '置于底层';

  @override
  String get pageBackground => '页面背景';

  @override
  String searchMatchContext(Object snippet) {
    return '匹配上下文：$snippet';
  }

  @override
  String exportAnnotatedPages(Object n) {
    return '有标注的页面（$n）';
  }

  @override
  String exportNotePages(Object n) {
    return '笔记页（$n）';
  }

  @override
  String exportBookmarkedPages(Object n) {
    return '已加书签的页面（$n）';
  }

  @override
  String get eraserHighlighterOnly => '仅擦除荧光笔';

  @override
  String get eraserSizeSmall => '小号橡皮';

  @override
  String get eraserSizeMedium => '中号橡皮';

  @override
  String get eraserSizeLarge => '大号橡皮';

  @override
  String get readerHighlightSelection => '高亮';

  @override
  String get readerQuoteSelection => '摘录';

  @override
  String get readerHighlightedNotice => '已高亮所选文本';

  @override
  String get readerQuotedNotice => '已摘录到当前页';

  @override
  String readerJumpBack(String page) {
    return '返回 $page';
  }

  @override
  String get outlineFilterHint => '筛选目录';

  @override
  String get quickShapeSnapped => '已吸附为标准图形';

  @override
  String get brushKind => '笔型';

  @override
  String get brushBallpoint => '圆珠笔';

  @override
  String get brushFountain => '钢笔';

  @override
  String get brushCalligraphy => '毛笔';

  @override
  String get brushMarker => '马克笔';

  @override
  String get brushPencil => '铅笔';

  @override
  String get brushDashed => '虚线笔';

  @override
  String get readerTheme => '阅读主题';

  @override
  String get readerThemePaper => '纯白';

  @override
  String get readerThemeSepia => '护眼米';

  @override
  String get readerThemeMint => '豆沙绿';

  @override
  String get readerThemeDark => '深色';

  @override
  String get navTabAnnotations => '批注';

  @override
  String get annotationsEmptyTitle => '暂无批注';

  @override
  String get annotationsEmptyBody => '在书籍中添加的高亮、文本框与手写批注将汇总于此。';

  @override
  String get copyAnnotationsMarkdown => '复制批注为 Markdown';

  @override
  String get inkSmoothing => '防抖平滑';

  @override
  String get zoomWindow => '放大书写窗';

  @override
  String get zoomWindowNextLine => '换行';

  @override
  String get zoomWindowAdvance => '向右推进';

  @override
  String get zoomWindowBack => '向左回退';

  @override
  String get recolorStrokes => '修改笔迹颜色';

  @override
  String get convertToShape => '转为标准图形';

  @override
  String get strokeStyle => '笔迹样式';

  @override
  String get rotateSelection => '旋转选区';

  @override
  String get pageMargins => '页面留白';

  @override
  String get marginsPresetNone => '无留白';

  @override
  String get marginsPresetRight => '右侧笔记栏';

  @override
  String get marginsPresetBottom => '底部笔记栏';

  @override
  String get marginsPresetWide => '四周加宽';

  @override
  String get marginTop => '上';

  @override
  String get marginRight => '右';

  @override
  String get marginBottom => '下';

  @override
  String get marginLeft => '左';

  @override
  String get exportPdfPreserveText => '保留可选中文本层';

  @override
  String get exportPdfPreserveTextHint => '保留原 PDF 文字，支持复制与全文检索';

  @override
  String get epubReflowMode => '重排阅读';

  @override
  String get epubFixedMode => '原版页面';

  @override
  String get epubThemePaper => '纸白';

  @override
  String get epubThemeSepia => '护眼黄';

  @override
  String get epubThemeMint => '护眼绿';

  @override
  String get epubThemeDark => '夜间';

  @override
  String get scrollAnnotate => '滚动批注';

  @override
  String get scrollBrowse => '滚动';

  @override
  String get bgCornell => '康奈尔';

  @override
  String get bgTodo => '清单';

  @override
  String get bgMusic => '五线谱';

  @override
  String get bgIsometric => '等轴网格';

  @override
  String get splitScreenOpen => '分屏对照';

  @override
  String get splitScreenClose => '关闭分屏';

  @override
  String get splitScreenSwap => '交换左右屏';

  @override
  String splitScreenQuotedNotice(String title) {
    return '已摘录至《$title》';
  }

  @override
  String get splitNotesSuffix => '笔记';

  @override
  String get focusMode => '专注模式';

  @override
  String get exitFocusMode => '退出专注模式';

  @override
  String get documentDetails => '文档详情';

  @override
  String get documentType => '类型';

  @override
  String get documentAuthor => '作者';

  @override
  String get documentAnnotations => '批注数';

  @override
  String get navLibrary => '资料库';

  @override
  String get navTodo => '待办';

  @override
  String get navMemo => '便签';

  @override
  String get todoMyDay => '我的一天';

  @override
  String get todoImportant => '重要';

  @override
  String get todoPlanned => '计划内';

  @override
  String get todoAll => '全部';

  @override
  String get todoTasks => '任务';

  @override
  String get todoLists => '清单';

  @override
  String get todoNewList => '新建清单';

  @override
  String get todoRenameList => '重命名清单';

  @override
  String get todoDeleteList => '删除清单';

  @override
  String get todoDeleteListConfirm => '删除此清单？其中的任务可保留并移回「任务」。';

  @override
  String get todoDeleteListAndTasks => '同时删除任务';

  @override
  String get todoKeepTasks => '移回「任务」';

  @override
  String get todoListNameHint => '清单名称';

  @override
  String get todoAddTaskHint => '添加任务';

  @override
  String get todoSearchHint => '搜索任务';

  @override
  String todoCompletedSection(int count) {
    return '已完成 ($count)';
  }

  @override
  String get todoEmptyTitle => '一切井然有序';

  @override
  String get todoEmptyBody => '在下方输入框添加待办任务，开始规划你的一天。';

  @override
  String get todoAddToMyDay => '添加到「我的一天」';

  @override
  String get todoAddedToMyDay => '已加入我的一天';

  @override
  String get todoAddDueDate => '添加截止日期';

  @override
  String get todoDueToday => '今天';

  @override
  String get todoDueTomorrow => '明天';

  @override
  String get todoDueNextWeek => '下周';

  @override
  String get todoPickDate => '选择日期';

  @override
  String get todoClearDate => '清除截止日期';

  @override
  String get todoOverdue => '已逾期';

  @override
  String get todoSteps => '步骤';

  @override
  String get todoAddStepHint => '添加步骤';

  @override
  String get todoNoteHint => '添加备注';

  @override
  String get todoMoveToList => '移动到清单';

  @override
  String get todoTaskDetail => '任务详情';

  @override
  String get todoDeleteTask => '删除任务';

  @override
  String todoCreatedOn(String date) {
    return '创建于 $date';
  }

  @override
  String get memoTitle => '便签';

  @override
  String get memoSearchHint => '搜索便签';

  @override
  String get memoPinnedOnly => '置顶';

  @override
  String get memoComposerHint => '像发消息给自己一样记录便签（支持 Markdown）…';

  @override
  String get memoSend => '发送';

  @override
  String get memoAddImage => '添加图片';

  @override
  String get memoAddAttachment => '添加附件';

  @override
  String get memoMarkdownBar => 'Markdown 格式';

  @override
  String get memoEmptyTitle => '发条消息给自己';

  @override
  String get memoEmptyBody =>
      '在下方输入文字、Markdown、图片或附件即可发送便签；点击任意消息气泡即可进入详情页继续完整编辑。';

  @override
  String get memoHasDetail => '含详情';

  @override
  String get memoTapToEditDetail => '点击编辑详情';

  @override
  String get memoDetailTitle => '便签详情';

  @override
  String get memoBasicSection => '消息气泡（基本文本）';

  @override
  String get memoDetailSection => '详情正文（单页笔记）';

  @override
  String get memoBasicHint => '气泡基本内容（支持 Markdown）…';

  @override
  String get memoDetailHint => '在这里编写完整的 Markdown 详情内容…';

  @override
  String get memoEditMode => '编辑';

  @override
  String get memoPreviewMode => '预览';

  @override
  String get memoPin => '置顶';

  @override
  String get memoUnpin => '取消置顶';

  @override
  String get memoCopyMarkdown => '复制 Markdown';

  @override
  String get memoOpenCanvas => '打开手写画布';

  @override
  String get memoPromoteToNote => '转为资料库笔记';

  @override
  String get memoPromotedSuccess => '已移入资料库笔记';

  @override
  String get memoDelete => '删除便签';

  @override
  String get memoDeleteConfirm => '永久删除这条便签及其全部图片和附件？';

  @override
  String get memoToday => '今天';

  @override
  String get memoYesterday => '昨天';

  @override
  String memoImagesCount(int count) {
    return '$count 张图片';
  }

  @override
  String memoFilesCount(int count) {
    return '$count 个附件';
  }

  @override
  String get memoSaved => '已保存';

  @override
  String get memoSaving => '正在保存…';

  @override
  String get saveToMemo => '存为便签';

  @override
  String get addToTodo => '加入待办';

  @override
  String get savedToMemoNotice => '已存至便签';

  @override
  String get addedToTodoNotice => '已加入待办';

  @override
  String get memoCreateTodo => '转为待办';

  @override
  String get memoCreatedTodoNotice => '已创建待办任务';

  @override
  String get memoTagsAll => '全部标签';

  @override
  String get memoInsertTag => '插入 #标签';

  @override
  String get memoLoadEarlier => '加载更早便签';

  @override
  String get searchScopeThisTab => '当前页';

  @override
  String get searchScopeAll => '全局';

  @override
  String get searchSectionDocuments => '文档';

  @override
  String get searchSectionTodos => '待办';

  @override
  String get searchSectionMemos => '便签';

  @override
  String get sourceLinkOpenFailed => '关联来源已不可用';

  @override
  String get todoRepeat => '重复';

  @override
  String get todoRepeatNone => '不重复';

  @override
  String get todoRepeatDaily => '每天';

  @override
  String get todoRepeatWeekdays => '工作日';

  @override
  String get todoRepeatWeekly => '每周';

  @override
  String get todoRepeatMonthly => '每月';

  @override
  String get todoSuggestions => '今日建议';

  @override
  String get todoSuggestionsEmpty => '暂无可推荐任务';

  @override
  String get paperTone => '纸张色调';

  @override
  String get paperTonePaper => '暖白';

  @override
  String get paperToneIvory => '象牙黄';

  @override
  String get paperToneSage => '青苔绿';

  @override
  String get paperToneSlate => '深岩黑';

  @override
  String get pageMultiSelect => '批量选择页面';

  @override
  String get pageBulkDuplicate => '批量复制';

  @override
  String get pageBulkDelete => '批量删除';

  @override
  String get inlineEditExpand => '全屏编辑';

  @override
  String get memoSketchAction => '随手画';

  @override
  String get memoSketchTitle => '随手涂鸦';

  @override
  String get memoSketchDone => '插入涂鸦';

  @override
  String get memoSketchClear => '清空';

  @override
  String get pastedFromClipboard => '已从剪贴板粘贴文本';

  @override
  String get studyHubTitle => '学习';

  @override
  String studyDueCount(int count) {
    return '$count 待复习';
  }

  @override
  String get studyAllCaughtUp => '当前卡片已全部复习完成！';

  @override
  String get studyNoCardsYet => '从书籍摘录、笔记或便签一键制卡，通过间隔重复高效记忆。';

  @override
  String get studyNewCard => '新建卡片';

  @override
  String get studyCardFront => '正面（问题 / 提示）';

  @override
  String get studyCardBack => '背面（答案 / 公式）';

  @override
  String get studyCardDeck => '卡组（可选）';

  @override
  String get studyShowAnswer => '显示答案';

  @override
  String get studyRateAgain => '重来';

  @override
  String get studyRateHard => '困难';

  @override
  String get studyRateGood => '良好';

  @override
  String get studyRateEasy => '简单';

  @override
  String studyStreakLabel(int days) {
    return '连续 $days 天';
  }

  @override
  String studyTotalReviews(int count) {
    return '累计 $count 次复习';
  }

  @override
  String get studyAddFlashcard => '制作为卡片';

  @override
  String get studyFlashcardAdded => '已加入记忆卡片';

  @override
  String get studyActivityHeatmap => '近 12 周学习热力图';

  @override
  String get studyAllDecks => '全部卡组';

  @override
  String get readerSmartCrop => '智能切边适配';

  @override
  String get readerSmartCropUnavailable => '当前页无可识别文本边界';

  @override
  String get brushTape => '遮挡胶带';

  @override
  String get tapeRevealAll => '揭开全部胶带';

  @override
  String get tapeCoverAll => '遮盖全部胶带';

  @override
  String get toolLaser => '激光笔';

  @override
  String get focusTimerTitle => '专注计时';

  @override
  String get focusTimerStart => '开始';

  @override
  String get focusTimerPause => '暂停';

  @override
  String get focusTimerResume => '继续';

  @override
  String get focusTimerReset => '重置';

  @override
  String get focusTimerDone => '本轮专注已完成！';

  @override
  String get memoRediscoverTitle => '每日回顾';

  @override
  String get memoRediscoverShuffle => '换一条';

  @override
  String get commandPaletteTitle => '闪电跳转与命令面板';

  @override
  String get commandPaletteHint => '输入命令或搜索文档、便签、待办…';

  @override
  String get commandPaletteEmpty => '未找到匹配的命令或内容';

  @override
  String get studyExportTsv => '复制为 Anki TSV';

  @override
  String get studyImportTsv => '导入 Anki TSV';

  @override
  String get studyImportTsvHint => '粘贴制表符分隔文本：正面<TAB>背面<TAB>卡组';

  @override
  String studyImportedCount(int count) {
    return '已导入 $count 张卡片';
  }

  @override
  String get exportPdfTapeMode => '记忆遮挡胶带';

  @override
  String get exportPdfTapeCovered => '测验（遮挡）';

  @override
  String get exportPdfTapeRevealed => '答案（半透）';

  @override
  String get exportPdfTapeHidden => '隐藏胶带';

  @override
  String get readerLayoutSpread => '双页对开';

  @override
  String get readerSpreadCoverSolo => '封面单页显示';

  @override
  String readerEtaMinutes(int minutes) {
    return '约剩 $minutes 分钟';
  }

  @override
  String get readerEtaLessThanMin => '不足 1 分钟';

  @override
  String get stampsTitle => '印章与图示';

  @override
  String get stampsBuiltIn => '内置图示';

  @override
  String get stampsCustom => '我的印章';

  @override
  String get stampsEmptyCustom => '用套索选中笔迹并选择“保存为印章”，即可创建个人常用图示库。';

  @override
  String get stampSaveSelection => '保存为印章';

  @override
  String get stampNameHint => '印章名称';

  @override
  String get stampSavedNotice => '已保存到我的印章';

  @override
  String get stampDelete => '删除印章';

  @override
  String get stampLimitReached => '最多支持保存 12 个自定义印章';

  @override
  String get stampStar => '星标';

  @override
  String get stampImportant => '重点';

  @override
  String get stampQuestion => '疑问';

  @override
  String get stampCheck => '完成';

  @override
  String get stampCallout => '批注框';

  @override
  String get stampBracket => '括号强调';

  @override
  String get stampAxes => '平面坐标系';

  @override
  String get stampVenn => '维恩图';

  @override
  String get stampDiamond => '流程菱形';

  @override
  String get stampRightTriangle => '直角三角形';

  @override
  String get navTabLinks => '关联';

  @override
  String get backlinksTitle => '知识关联';

  @override
  String get backlinksAllPages => '全文档';

  @override
  String backlinksThisPage(String label) {
    return '第 $label 页';
  }

  @override
  String get backlinksEmpty => '在阅读中选中文字创建便签、记忆卡片或待办后，关联知识会自动汇聚于此。';

  @override
  String get backlinksFlashcards => '记忆卡片';

  @override
  String get backlinksMemos => '便签';

  @override
  String get backlinksTodos => '待办';

  @override
  String backlinksReviewCards(int count) {
    return '复习 $count 张卡片';
  }

  @override
  String get harvestDigestCopy => '复制高亮摘录 (MD)';

  @override
  String get harvestFlashcards => '提取记忆卡片';

  @override
  String get harvestDialogTitle => '从高亮与遮挡胶带提取卡片';

  @override
  String get harvestEmpty => '在书籍文字上使用荧光笔或记忆遮挡胶带，即可一键提取填空与摘录卡片。';

  @override
  String harvestCreateSelected(int count) {
    return '创建 $count 张卡片';
  }

  @override
  String harvestCreatedCount(int count) {
    return '已创建 $count 张关联卡片';
  }

  @override
  String get harvestBadgeTape => '遮挡胶带';

  @override
  String get harvestBadgeHighlight => '高亮摘录';

  @override
  String get toolRuler => '直尺';

  @override
  String get rulerHide => '隐藏直尺';

  @override
  String get mathComposerToggle => '公式栏';

  @override
  String get mathCatCommon => '常用';

  @override
  String get mathCatCalculus => '微积分';

  @override
  String get mathCatAlgebra => '线代';

  @override
  String get mathCatGreek => '希腊';

  @override
  String get mathCatRelations => '符号';

  @override
  String markdownStatsSummary(int words, int minutes) {
    return '$words 字 · 约 $minutes 分钟';
  }

  @override
  String markdownHeadingsCount(int count) {
    return '$count 个标题';
  }

  @override
  String get workspaceHealthTitle => '存储与健康检查';

  @override
  String get workspaceHealthOk => '数据库完整性校验通过';

  @override
  String get workspaceHealthIssue => '检测到完整性告警';

  @override
  String get workspaceHealthBooks => '书籍';

  @override
  String get workspaceHealthNotes => '笔记';

  @override
  String get workspaceHealthCatalog => '索引与日志';

  @override
  String get workspaceHealthOptimize => '优化并压缩存储';

  @override
  String workspaceHealthOptimized(String saved) {
    return '存储已优化（释放 $saved）';
  }

  @override
  String get coverStudioTitle => '自定义封面';

  @override
  String get coverStylePagePreview => '首页预览';

  @override
  String get coverStyleClassic => '经典精装';

  @override
  String get coverStyleBand => '腰封';

  @override
  String get coverStyleLinen => '布纹';

  @override
  String get coverStyleMinimal => '极简';

  @override
  String get coverStyleLeather => '皮面手账';

  @override
  String get vaultBackupTitle => '本地知识库备份';

  @override
  String get vaultBackupExport => '导出完整备份';

  @override
  String get vaultBackupRestore => '从备份恢复';

  @override
  String vaultBackupExportSuccess(int count, String size) {
    return '备份已保存（$count 个文档，$size）';
  }

  @override
  String get vaultBackupRestoreTitle => '确认恢复知识库备份？';

  @override
  String vaultBackupRestoreBody(int count, String size) {
    return '此备份包含 $count 个文档（$size）。恢复前会自动归档当前资料库，数据不会丢失。';
  }

  @override
  String get vaultBackupRestoreConfirm => '立即恢复';

  @override
  String vaultBackupRestoreSuccess(int count) {
    return '已恢复知识库（$count 个文档）';
  }

  @override
  String get vaultBackupInvalid => '备份文件无效或已损坏';

  @override
  String get knowledgeGraphTitle => '知识图谱';

  @override
  String get knowledgeGraphEmpty => '在笔记或便签中使用 [[标题]]、摘录或 #标签，即可生成知识图谱';

  @override
  String get knowledgeGraphFilterAll => '全部';

  @override
  String get knowledgeGraphFilterTags => '标签';

  @override
  String get knowledgeGraphFilterDecks => '卡组';

  @override
  String knowledgeGraphConnections(int count) {
    return '$count 条关联';
  }

  @override
  String get knowledgeGraphOpenNode => '打开';

  @override
  String get knowledgeGraphRecenter => '重置视角';

  @override
  String get knowledgeGraphSearchHint => '筛选图谱节点…';

  @override
  String get knowledgeGraphLocalOnly => '局部 1 跳';

  @override
  String get wikiLinkCreateTitle => '创建关联笔记？';

  @override
  String wikiLinkCreateBody(String title) {
    return '尚未找到名为“$title”的笔记，是否立即创建并打开？';
  }

  @override
  String wikiLinkNotFound(String title) {
    return '未找到笔记“$title”';
  }

  @override
  String get backlinksMentions => '双链提及';

  @override
  String get copyPageLink => '复制页面双链';

  @override
  String get pageLinkCopied => '已复制页面双链';

  @override
  String get wikiLinkPeekOpenInSplit => '分屏打开';

  @override
  String get wikiLinkPeekCreate => '创建笔记';

  @override
  String get wikiLinkPeekMissing => '该笔记尚未创建。';

  @override
  String get wikiLinkPeekEmpty => '当前页暂无文本预览。';

  @override
  String wikiLinkPeekPageBadge(int page, int total) {
    return '第 $page / $total 页';
  }

  @override
  String get pinToStudyBoard => '固定到学习白板';

  @override
  String get pinnedToStudyBoard => '已固定到学习白板';

  @override
  String get studyBoardSuffix => '学习白板';

  @override
  String get connectSelectedCards => '连接卡片';

  @override
  String connectedCardsNotice(int count) {
    return '已建立 $count 条连线';
  }

  @override
  String get copySelectionOutline => '复制大纲';

  @override
  String get selectionOutlineCopied => '已复制整合大纲';

  @override
  String get flashcardsFromSelection => '生成闪卡';

  @override
  String flashcardsCreatedFromCards(int count) {
    return '已生成 $count 张闪卡';
  }

  @override
  String get clipRegionToStudyBoard => '框选截图到学习白板';

  @override
  String get regionSnapshotTitle => '框选内容';

  @override
  String get regionSnapshotHint => '拖动四角框选插图、公式或段落';

  @override
  String get autoArrangeCards => '自动排布';

  @override
  String autoArrangedNotice(int count) {
    return '已自动排布 $count 张卡片';
  }

  @override
  String get studyScratchpad => '草稿板';

  @override
  String get studyScratchpadClear => '清空';

  @override
  String get studyScratchpadHint => '在此手写演算或默写…';

  @override
  String get studyCramMode => '考前速刷';

  @override
  String get studyCramExit => '退出速刷';

  @override
  String get studyCramAgain => '再练一次';

  @override
  String get studyCramGotIt => '掌握了';

  @override
  String studyCramProgress(int done, int total) {
    return '已刷 $done / $total 张';
  }

  @override
  String get studyBrowseCards => '浏览卡片';

  @override
  String get studyBrowseSearchHint => '搜索记忆卡片…';

  @override
  String get studyEditCard => '编辑记忆卡片';

  @override
  String get studyCardUpdated => '记忆卡片已更新';

  @override
  String get studyOcclusionCaptionHint => '图注 / 笔记（保留遮罩原图）';

  @override
  String get studyClozeButton => '挖空';

  @override
  String studyClozeCountBadge(int count) {
    return '将生成 $count 张挖空卡片';
  }

  @override
  String get studyClozeExtraBackHint => '补充解析（挖空卡可留空）';

  @override
  String studyMasteredLabel(int count) {
    return '已掌握 $count';
  }

  @override
  String studyLearningLabel(int count) {
    return '学习中 $count';
  }

  @override
  String studyNewLabel(int count) {
    return '新卡片 $count';
  }

  @override
  String get studyForecast7d => '未来 7 天待复习预测';

  @override
  String get studyCramFilterAll => '全部随机';

  @override
  String get studyCramFilterWeakest => '薄弱优先';

  @override
  String get studyCramFilterDueSoon => '7 天内到期';

  @override
  String get studyCramFilterEmpty => '当前筛选条件下没有可练习的卡片';

  @override
  String studyClozeBlankHint(String hint) {
    return '挖空提示：$hint';
  }

  @override
  String get studyClozeHiddenBlank => '隐藏挖空';

  @override
  String get studySwapFrontBack => '互换正反面';

  @override
  String get studySchedulerSettings => '记忆调度算法';

  @override
  String get studySchedulerFsrs => 'FSRS-5（推荐）';

  @override
  String get studySchedulerSm2 => 'SM-2（经典）';

  @override
  String studyDesiredRetention(int percent) {
    return '目标记忆保留率：$percent%';
  }

  @override
  String get studyFsrsDescription =>
      'FSRS-5 为每张卡片独立建模记忆稳定性与难度，同等保留率下可减少约 25% 复习负担。';

  @override
  String get studyImportApkg => '导入 Anki 卡包 (.apkg)';

  @override
  String get studyExportApkg => '导出 Anki 卡包 (.apkg)';

  @override
  String studyExportApkgSuccess(int count) {
    return '已导出 $count 张卡片至 Anki .apkg';
  }

  @override
  String studyAvgRetention(int percent) {
    return '记忆率 $percent%';
  }

  @override
  String get errorUnsupportedApkgFormat =>
      '该 Anki 卡包使用了新版 .anki21b 格式，请在 Anki 导出时勾选“支持旧版 Anki”后重试。';

  @override
  String get studySchedulerReadOnlyHint => '当前资料库为只读模式，更改仅对本次会话生效。';

  @override
  String get synthesizeMindmap => '一键生成思维导图';

  @override
  String get synthesizeMindmapTitle => '书籍思维导图合成';

  @override
  String synthesizeMindmapSummary(int chapters, int excerpts) {
    return '基于 $chapters 个章节与 $excerpts 条高亮/笔记，在学习白板生成交互式思维导图。';
  }

  @override
  String get synthesizeMindmapPopulatedOnly => '仅包含有摘录的章节';

  @override
  String get synthesizeMindmapPopulatedOnlyHint => '跳过暂无高亮或笔记的空白章节';

  @override
  String synthesizeMindmapAdded(int nodes) {
    return '已向学习白板同步 $nodes 个导图节点';
  }

  @override
  String get synthesizeMindmapUpToDate => '学习白板思维导图已是最新';

  @override
  String synthesizeMindmapPagesGroup(int start, int end) {
    return '第 $start–$end 页';
  }

  @override
  String synthesizeMindmapPageGroupedSummary(int excerpts) {
    return '将 $excerpts 条高亮/笔记按页码区间分组，生成可交互的思维导图到学习白板。';
  }

  @override
  String get synthesizeMindmapEmptyNotice =>
      '暂未检测到可生成导图的章节或文字高亮/笔记，请先添加文字高亮或批注笔记。';

  @override
  String get errorLayerLocked => '学习白板上的图层已全部锁定或隐藏。';

  @override
  String get mindmapAddChild => '添加子节点';

  @override
  String get mindmapAddSibling => '添加同级节点';

  @override
  String get mindmapSelectBranch => '选中整支';

  @override
  String get mindmapRelayoutTree => '一键重排导图';

  @override
  String mindmapRelayoutDone(int count) {
    return '已重排 $count 个导图节点';
  }

  @override
  String mindmapCollapseBranch(int count) {
    return '折叠分支 ($count)';
  }

  @override
  String mindmapExpandBranch(int count) {
    return '展开分支 ($count)';
  }

  @override
  String get mindmapExpandAll => '展开全部导图分支';

  @override
  String mindmapBranchSelected(int count) {
    return '已选中分支中 $count 个节点';
  }

  @override
  String get cardTintAction => '卡片底色';

  @override
  String get cardTintNone => '无背景';

  @override
  String get cardTintPaper => '纸面卡片';

  @override
  String get cardTintAmber => '暖琥珀';

  @override
  String get cardTintSage => '鼠尾草绿';

  @override
  String get cardTintSky => '天空蓝';

  @override
  String get cardTintLavender => '薰衣草紫';

  @override
  String get cardTintRose => '柔玫瑰';

  @override
  String get noteSearchHint => '在文档中查找…';

  @override
  String get spatialMinimap => '全局缩略地图';

  @override
  String get todoFromNotes => '来自笔记';

  @override
  String get todoFromNotesEmpty => '笔记与便签中暂无待办清单';

  @override
  String get todoFromNotesEmptyBody =>
      '在任意笔记、学习白板卡片或便签中写下 - [ ] 待办，即可在此双向同步管理。';

  @override
  String get todoJumpToSource => '定位出处';

  @override
  String cockpitDueCards(int count) {
    return '$count 张待复习';
  }

  @override
  String get cockpitAllCaughtUp => '今日已清零';

  @override
  String get cockpitReviewTitle => 'FSRS-5 复习';

  @override
  String get cockpitNoteTasksTitle => '笔记/便签待办';

  @override
  String cockpitOpenCount(int count) {
    return '$count 项未完成';
  }

  @override
  String get cockpitContinueReading => '继续阅读';

  @override
  String get mindmapPresent => '导图演示与主动回忆';

  @override
  String get mindmapRecallMode => '主动回忆遮罩（费曼模式）';

  @override
  String get mindmapTapToRecall => '点击回忆';

  @override
  String get mindmapRevealCard => '揭示';

  @override
  String get mindmapPrevStep => '上一步';

  @override
  String get mindmapNextStep => '下一步';

  @override
  String get mindmapGenerateQuiz => '生成 FSRS-5 测验卡片';

  @override
  String mindmapQuizCreated(int count) {
    return '已从导图生成 $count 张 FSRS-5 记忆卡';
  }

  @override
  String get mindmapQuizUpToDate => '该导图的测验记忆卡均已在卡组中';

  @override
  String get mindmapQuizStudyNow => '立即复习';

  @override
  String get shapeDoubleArrow => '双向箭头';

  @override
  String get shapeRoundedRect => '圆角矩形';

  @override
  String get shapeDiamond => '菱形';

  @override
  String get shapeTriangle => '三角形';

  @override
  String get scribbleToErase => '涂抹擦除';

  @override
  String get scribbleToEraseSubtitle => '无需切换橡皮，在笔迹上来回涂划即可一键擦除';

  @override
  String scribbleErased(int count) {
    return '已擦除 $count 笔';
  }

  @override
  String get smartStraightHighlighter => '荧光笔自动拉直';

  @override
  String get smartStraightHighlighterSubtitle => '抬笔时自动将接近水平或垂直的荧光笔拉成笔直高光条';

  @override
  String get strokeStyleAction => '笔迹颜色与粗细';

  @override
  String get paletteModeAll => '全部';

  @override
  String get paletteModeActions => '> 命令';

  @override
  String get paletteModeOutline => '# 目录';

  @override
  String get paletteModeCards => '? 卡片';

  @override
  String get paletteModeTasks => '@ 待办';

  @override
  String get paletteSectionRecent => '最近打开';

  @override
  String get paletteSectionActiveDoc => '当前文档';

  @override
  String get paletteSectionBookmarks => '书签';

  @override
  String get paletteSectionFlashcards => '记忆卡';

  @override
  String get paletteNoMatches => '未找到匹配的命令、文档或待办';

  @override
  String get paletteCycleTheme => '切换阅读主题';

  @override
  String get paletteToggleReaderLayout => '切换阅读排版';

  @override
  String get paletteFitContent => '画布适应全部内容';

  @override
  String get paletteImageOcclusionCard => '图像遮挡记忆卡';

  @override
  String get companionPeekTitle => '伴读笔记速览';

  @override
  String get companionPeekOpenFull => '全屏打开白板';

  @override
  String get companionPeekEmpty => '在下方随时记录灵感或 - [ ] 待办，自动附加当前页双向锚点链接。';

  @override
  String companionPeekInputHint(String page) {
    return '记录第 $page 页笔记…';
  }

  @override
  String get companionPeekSave => '固定到伴随白板';

  @override
  String get digestStudioTitle => '知识回响与 #标签';

  @override
  String get digestDailyEchoes => '今日回响';

  @override
  String get digestShuffle => '换一批回响';

  @override
  String get digestSearchHint => '筛选摘录、卡片或 #标签…';

  @override
  String get digestEmpty => '暂无匹配的摘录、学习卡片或 #标签 笔记。';

  @override
  String get digestCockpitTitle => '今日回响';

  @override
  String get digestCockpitSubtitle => '跨库摘录与 #标签';

  @override
  String get digestFlashcardPrompt => '回忆这条笔记要点';

  @override
  String get digestFlashcardCreated => '已加入 FSRS-5 复习卡组';

  @override
  String get audioNotesTitle => '语音笔记';

  @override
  String get audioRecord => '开始录音';

  @override
  String get audioStopSave => '停止保存';

  @override
  String get audioPlay => '播放';

  @override
  String get audioPause => '暂停';

  @override
  String get audioSpeed => '倍速播放';

  @override
  String audioSyncedStrokes(int count) {
    return '已同步 $count 处笔迹';
  }

  @override
  String get audioEmpty => '边写笔记边录音，回放时墨迹将随声音逐笔点亮，点选笔迹即可秒跳对应瞬间。';

  @override
  String get audioUnsupported => '语音录制当前仅支持 Android 真机。';

  @override
  String get audioPermissionDenied => '录制语音笔记需要麦克风权限。';

  @override
  String audioDefaultTitle(int number) {
    return '录音 $number';
  }

  @override
  String get audioDeleteConfirm => '确定删除这段录音？';

  @override
  String get insightsTitle => '学习与阅读洞察';

  @override
  String get insightsCockpitTitle => '学习洞察';

  @override
  String get insightsCockpitSubtitle => '热力图与目标环';

  @override
  String insightsStreakDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已连续学习 $count 天',
      zero: '今日开启连胜',
    );
    return '$_temp0';
  }

  @override
  String insightsBestStreak(int count) {
    return '最长 $count 天';
  }

  @override
  String get insightsTodayRings => '今日目标圆环';

  @override
  String get insightsFocusMinutes => '专注';

  @override
  String get insightsReviewsCount => '复习';

  @override
  String get insightsPagesRead => '阅读';

  @override
  String get insightsAudioMinutes => '录音';

  @override
  String get insightsHeatmapTitle => '12 周学习热力图';

  @override
  String get insightsHeatmapHint => '点按任意日期查看当日明细';

  @override
  String get insightsActiveBooks => '在读书籍进度与预计完读';

  @override
  String get insightsNoBooks => '导入 PDF 或 EPUB 书籍后，这里将自动追踪阅读进度与预计剩余时长。';

  @override
  String insightsPagesLeft(int count, int minutes) {
    return '剩余 $count 页 · 约 $minutes 分钟';
  }

  @override
  String get insightsKnowledgeAudio => '记忆留存与语音笔记';

  @override
  String insightsAudioSummary(int sessions, int minutes) {
    return '$sessions 条语音笔记 · 累计 $minutes 分钟';
  }

  @override
  String get insightsCopyWeeklyReport => '复制周报 Markdown';

  @override
  String get insightsWeeklyReportCopied => '已复制本周学习洞察 Markdown 报告';

  @override
  String get insightsDailyGoalPreset => '每日目标';

  @override
  String get splitEmptyPickerTitle => '选择分屏文档';

  @override
  String get splitCreateCompanionNote => '新建伴读笔记';

  @override
  String get settingsGestures => '手势';

  @override
  String get multiFingerGestures => '多指轻点撤销 / 重做';

  @override
  String get multiFingerGesturesSubtitle => '双指轻点撤销，三指轻点重做';

  @override
  String get quickShapeGesture => '一笔成形';

  @override
  String get quickShapeGestureSubtitle => '画完线条或图形后停顿片刻，自动吸附为标准几何图形';

  @override
  String get openInBrowser => '打开';

  @override
  String get openExternalLinkFailed => '无法在浏览器中打开此链接。';

  @override
  String get captureSendToNote => '发送到笔记 / 画板';

  @override
  String get captureTabMemo => '便签';

  @override
  String get captureTabTodo => '待办';

  @override
  String get captureTabNote => '笔记 / 画板';

  @override
  String captureIncludeLink(String link) {
    return '附带双链 $link';
  }

  @override
  String get captureQuoteFormat => '引用格式';

  @override
  String get captureMemoHint => '补充想法、自由编辑原文或输入 #标签…';

  @override
  String get captureTagHint => '添加标签（不含空格）';

  @override
  String get captureTagConflictHint => '标签不含空格及 _ * 等 Markdown 符号，避免与 # 标题冲突';

  @override
  String get captureTodoTitleLabel => '待办标题';

  @override
  String get captureTodoNoteLabel => '备注与摘录';

  @override
  String get captureTodoListLabel => '所属清单';

  @override
  String get captureDueNone => '无截止日';

  @override
  String get captureDueTomorrow => '明天';

  @override
  String get captureTargetDocLabel => '目标笔记 / 画板';

  @override
  String get captureCurrentSplitBadge => '当前分屏';

  @override
  String get captureNewNote => '新建笔记';

  @override
  String get captureNewBoard => '新建画板';

  @override
  String get captureNoteBodyLabel => '卡片内容（支持 Markdown 与双链）';

  @override
  String get captureSendButton => '保存';

  @override
  String captureSentToNote(String title) {
    return '已发送到「$title」';
  }

  @override
  String get captureNoNotesYet => '暂无笔记或画板，可点击下方按钮新建。';

  @override
  String get captureSelection => '收集到便签 / 待办 / 笔记';

  @override
  String get clipRegionToClipboard => '框选截图到剪贴板';

  @override
  String get clippedToClipboardNotice => '已复制截图到剪贴板';

  @override
  String get readerSpreadRequiresWide => '横屏或宽屏状态下可使用对页双开';

  @override
  String get readerLayoutPagedShort => '分页';

  @override
  String get readerLayoutScrollShort => '滚动';

  @override
  String get readerLayoutSpreadShort => '双页';

  @override
  String infiniteSheetLabel(int current, int total) {
    return '画纸 $current / $total';
  }

  @override
  String get infiniteAddSheet => '新建画纸';

  @override
  String get infiniteSheetsTitle => '画纸';

  @override
  String infiniteSheetDefaultName(int index) {
    return '画纸 $index';
  }

  @override
  String get renameSheet => '重命名画纸';

  @override
  String get renamePage => '重命名页面';

  @override
  String get sheetNameHint => '画纸名称（留空使用默认名称）';

  @override
  String get infiniteResetOrigin => '回到左上角原点';
}
