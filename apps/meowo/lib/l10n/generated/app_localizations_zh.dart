// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get appTitle => '喵记 Meowo';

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
  String get newDocument => '新建';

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
  String get kindPaged => '书页';

  @override
  String get kindInfinite => '无极画布';

  @override
  String get kindBook => '喵书籍';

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
}
