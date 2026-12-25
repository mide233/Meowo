import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../ui/controls.dart';
import '../../ui/motion.dart';
import 'book_raster.dart';
import 'editor_controller.dart';

enum EpubTheme { paper, sepia, mint, dark }

/// True reflowable EPUB reader powered by native MuPDF `fz_layout_document`
/// streaming directly from the SQLite asset BLOB with zero temp files.
class EpubReflowView extends StatefulWidget {
  const EpubReflowView({
    super.key,
    required this.controller,
    required this.onExitReflow,
    this.onChromeToggle,
  });

  final EditorController controller;
  final VoidCallback onExitReflow;
  final VoidCallback? onChromeToggle;

  @override
  State<EpubReflowView> createState() => _EpubReflowViewState();
}

class _EpubReflowViewState extends State<EpubReflowView> {
  double _fontSize = 15.0;
  EpubTheme _theme = EpubTheme.paper;
  int _pageIndex = 0;
  int _pageCount = 1;
  EpubReflowPage? _page;
  ui.Image? _pageImage;
  final List<ui.Image> _pendingDisposeImages = <ui.Image>[];
  bool _loading = true;
  Object? _error;
  Size _lastLayoutSize = Size.zero;
  int _requestGeneration = 0;
  Timer? _debounce;
  Timer? _fontDebounce;

  static EpubTheme _fromReadingTheme(ReadingTheme theme) {
    switch (theme) {
      case ReadingTheme.paper:
        return EpubTheme.paper;
      case ReadingTheme.sepia:
        return EpubTheme.sepia;
      case ReadingTheme.mint:
        return EpubTheme.mint;
      case ReadingTheme.dark:
        return EpubTheme.dark;
    }
  }

  static ReadingTheme _toReadingTheme(EpubTheme theme) {
    switch (theme) {
      case EpubTheme.paper:
        return ReadingTheme.paper;
      case EpubTheme.sepia:
        return ReadingTheme.sepia;
      case EpubTheme.mint:
        return ReadingTheme.mint;
      case EpubTheme.dark:
        return ReadingTheme.dark;
    }
  }

  @override
  void initState() {
    super.initState();
    _pageIndex = widget.controller.pageIndex;
    _theme = _fromReadingTheme(widget.controller.readingTheme);
  }

  void _retirePageImage(ui.Image? image) {
    if (image == null) return;
    _pendingDisposeImages.add(image);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_pendingDisposeImages.remove(image)) {
        image.dispose();
      }
    });
  }

  void _disposeAllPageImages() {
    _pageImage?.dispose();
    _pageImage = null;
    for (final img in _pendingDisposeImages) {
      img.dispose();
    }
    _pendingDisposeImages.clear();
  }

  @override
  void didUpdateWidget(covariant EpubReflowView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _requestGeneration++;
      _debounce?.cancel();
      _fontDebounce?.cancel();
      _pageIndex = widget.controller.pageIndex;
      _theme = _fromReadingTheme(widget.controller.readingTheme);
      _page = null;
      _loading = false;
      _error = null;
      final oldImage = _pageImage;
      _pageImage = null;
      _retirePageImage(oldImage);
      _lastLayoutSize = Size.zero;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _fontDebounce?.cancel();
    _disposeAllPageImages();
    super.dispose();
  }

  Size _layoutTargetFor(Size viewport) {
    final targetWidth = math.min(680.0, math.max(240.0, viewport.width - 32));
    final targetHeight = math.max(300.0, viewport.height - 136);
    return Size(
      (targetWidth / 16).round() * 16.0,
      (targetHeight / 16).round() * 16.0,
    );
  }

  void _scheduleLoad(Size viewport, {bool immediate = false}) {
    final rounded = _layoutTargetFor(viewport);
    if (!immediate && rounded == _lastLayoutSize && _page != null) return;
    _lastLayoutSize = rounded;
    _debounce?.cancel();
    if (immediate) {
      unawaited(_loadPage(rounded));
    } else {
      _debounce = Timer(const Duration(milliseconds: 90), () {
        if (!mounted) return;
        unawaited(_loadPage(rounded));
      });
    }
  }

  Future<void> _loadPage(Size layoutSize) async {
    final gen = ++_requestGeneration;
    final activeController = widget.controller;
    final docId = activeController.documentId;
    final dpr = mounted
        ? (MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0)
            .clamp(1.0, 3.0)
            .toDouble()
        : 1.0;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final result = await activeController.repository.getEpubReflowPage(
        docId,
        pageIndex: _pageIndex,
        width: layoutSize.width,
        height: layoutSize.height,
        fontSize: _fontSize,
      );
      if (!mounted ||
          gen != _requestGeneration ||
          !identical(widget.controller, activeController)) {
        return;
      }
      ui.Image? decoded;
      try {
        final rendered = await activeController.repository.renderEpubReflowRgba(
          docId,
          result.pageIndex,
          width: layoutSize.width,
          height: layoutSize.height,
          fontSize: _fontSize,
          scale: dpr,
        );
        if (rendered != null && rendered.width > 0 && rendered.height > 0) {
          decoded = await decodeRgbaImage(
            rendered.pixels,
            rendered.width,
            rendered.height,
          );
        }
      } catch (_) {
        decoded = null;
      }
      if (!mounted ||
          gen != _requestGeneration ||
          !identical(widget.controller, activeController)) {
        decoded?.dispose();
        return;
      }
      final previous = _pageImage;
      setState(() {
        _page = result;
        _pageImage = decoded;
        _pageIndex = result.pageIndex;
        _pageCount = math.max(1, result.pageCount);
        _loading = false;
        _error = null;
      });
      _retirePageImage(previous);
    } catch (error) {
      if (!mounted ||
          gen != _requestGeneration ||
          !identical(widget.controller, activeController)) {
        return;
      }
      setState(() {
        _loading = false;
        _error = error;
      });
    }
  }

  void _goToPage(int index) {
    final clamped = index.clamp(0, math.max(0, _pageCount - 1)).toInt();
    if (clamped == _pageIndex && _page != null) return;
    setState(() => _pageIndex = clamped);
    if (_lastLayoutSize != Size.zero) {
      unawaited(_loadPage(_lastLayoutSize));
    }
  }

  Color get _bgColor => switch (_theme) {
    EpubTheme.paper => const Color(0xFFFFFFFF),
    EpubTheme.sepia => const Color(0xFFF6EFE0),
    EpubTheme.mint => const Color(0xFFE5F1E3),
    EpubTheme.dark => const Color(0xFF1A1B1E),
  };

  Color get _fgColor => switch (_theme) {
    EpubTheme.dark => const Color(0xFFE2E0DB),
    _ => const Color(0xFF2B2A27),
  };

  ColorFilter? get _pageColorFilter => switch (_theme) {
    EpubTheme.paper => null,
    EpubTheme.sepia => const ColorFilter.mode(
      Color(0xFFF6EFE0),
      BlendMode.multiply,
    ),
    EpubTheme.mint => const ColorFilter.mode(
      Color(0xFFE5F1E3),
      BlendMode.multiply,
    ),
    // Soft dark-mode luminance inversion that preserves readable contrast.
    EpubTheme.dark => const ColorFilter.matrix(<double>[
      -0.88, 0, 0, 0, 232,
      0, -0.88, 0, 0, 230,
      0, 0, -0.88, 0, 226,
      0, 0, 0, 1, 0,
    ]),
  };

  Future<void> _copyPageText() async {
    final text = _page?.text.trim() ?? '';
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(context.l10n.copied),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _showTypographySheet() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final l10n = context.l10n;
          final scheme = Theme.of(context).colorScheme;
          void updateFont(double next) {
            final clamped = next.clamp(10.0, 28.0);
            if ((clamped - _fontSize).abs() < 0.01) return;
            setState(() => _fontSize = clamped);
            setSheetState(() {});
            _fontDebounce?.cancel();
            _fontDebounce = Timer(const Duration(milliseconds: 120), () {
              if (!mounted || _lastLayoutSize == Size.zero) return;
              unawaited(_loadPage(_lastLayoutSize));
            });
          }

          void updateTheme(EpubTheme next) {
            if (next == _theme) return;
            setState(() => _theme = next);
            setSheetState(() {});
            widget.controller.setReadingTheme(_toReadingTheme(next));
          }

          return Padding(
            key: const ValueKey('epub-typography-sheet'),
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.epubTypography,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    IconButton.filledTonal(
                      key: const ValueKey('epub-font-decrease'),
                      tooltip: '${l10n.fontSize} -',
                      onPressed: _fontSize > 10
                          ? () => updateFont(_fontSize - 2)
                          : null,
                      icon: const Icon(Icons.text_decrease, size: 20),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: MeowoExpressiveSlider(
                          value: _fontSize,
                          min: 10,
                          max: 28,
                          divisions: 9,
                          trackHeight: 8.0,
                          thumbHeight: 22.0,
                          semanticLabel: '${l10n.fontSize} ${_fontSize.round()} pt',
                          onChanged: updateFont,
                        ),
                      ),
                    ),
                    IconButton.filledTonal(
                      key: const ValueKey('epub-font-increase'),
                      tooltip: '${l10n.fontSize} +',
                      onPressed: _fontSize < 28
                          ? () => updateFont(_fontSize + 2)
                          : null,
                      icon: const Icon(Icons.text_increase, size: 20),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 44,
                      child: Text(
                        '${_fontSize.round()} pt',
                        key: const ValueKey('epub-font-size-label'),
                        textAlign: TextAlign.end,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    for (final entry in <(EpubTheme, Color, Color, String)>[
                      (
                        EpubTheme.paper,
                        const Color(0xFFFFFFFF),
                        const Color(0xFF23211E),
                        l10n.epubThemePaper,
                      ),
                      (
                        EpubTheme.sepia,
                        const Color(0xFFF6EFE0),
                        const Color(0xFF3E3022),
                        l10n.epubThemeSepia,
                      ),
                      (
                        EpubTheme.mint,
                        const Color(0xFFE5F1E3),
                        const Color(0xFF1F3624),
                        l10n.epubThemeMint,
                      ),
                      (
                        EpubTheme.dark,
                        const Color(0xFF1A1B1E),
                        const Color(0xFFE5E2DC),
                        l10n.epubThemeDark,
                      ),
                    ])
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Material(
                            color: Colors.transparent,
                            borderRadius: BorderRadius.circular(14),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              key: ValueKey('epub-theme-${entry.$1.name}'),
                              borderRadius: BorderRadius.circular(14),
                              onTap: () => updateTheme(entry.$1),
                              child: AnimatedContainer(
                                duration: MeowoMotion.reduce(context)
                                    ? Duration.zero
                                    : MeowoMotion.exitFast,
                                curve: Curves.easeOutCubic,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                  horizontal: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: entry.$2,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: _theme == entry.$1
                                        ? scheme.primary
                                        : scheme.outlineVariant,
                                    width: _theme == entry.$1 ? 2.2 : 1,
                                  ),
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _theme == entry.$1
                                          ? Icons.check_circle
                                          : Icons.text_fields,
                                      size: 18,
                                      color: _theme == entry.$1
                                          ? scheme.primary
                                          : entry.$3.withValues(alpha: 0.75),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      entry.$4,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: entry.$3,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(constraints.maxWidth, constraints.maxHeight);
        final target = _layoutTargetFor(viewport);
        if (_lastLayoutSize == Size.zero ||
            (target.width - _lastLayoutSize.width).abs() > 32 ||
            (target.height - _lastLayoutSize.height).abs() > 48) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _scheduleLoad(viewport);
          });
        }
        final page = _page;
        return AnimatedContainer(
          key: const ValueKey('epub-reflow-view'),
          duration: MeowoMotion.reduce(context)
              ? Duration.zero
              : MeowoMotion.enterFast,
          curve: Curves.easeOutCubic,
          color: _bgColor,
          child: Column(
            children: [
              // Clean MD3 reflow top bar: never overflows even on 360dp portrait phones.
              Material(
                color: _theme == EpubTheme.dark
                    ? const Color(0xFF242529)
                    : _bgColor,
                elevation: 0.5,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    key: const ValueKey('epub-reflow-controls'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              key: const ValueKey('epub-exit-reflow'),
                              onPressed: widget.onExitReflow,
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 6,
                                ),
                                minimumSize: const Size(0, 36),
                              ),
                              icon: Icon(
                                Icons.edit_note_outlined,
                                size: 18,
                                color: _fgColor,
                              ),
                              label: Text(
                                l10n.epubFixedMode,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: _fgColor, fontSize: 13),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        OutlinedButton.icon(
                          key: const ValueKey('epub-typography-button'),
                          onPressed: _showTypographySheet,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: _fgColor,
                            side: BorderSide(
                              color: _fgColor.withValues(alpha: 0.25),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            minimumSize: const Size(0, 36),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                          ),
                          icon: const Icon(Icons.text_fields, size: 16),
                          label: Text(
                            'Aa · ${_fontSize.round()}pt',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                        if ((page?.text.trim().isNotEmpty ?? false))
                          IconButton(
                            key: const ValueKey('epub-copy-text'),
                            tooltip: l10n.copy,
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              Icons.copy_outlined,
                              size: 19,
                              color: _fgColor,
                            ),
                            onPressed: _copyPageText,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              // Main reflowed page (native RGBA with graceful text fallback)
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onChromeToggle,
                  onHorizontalDragEnd: (details) {
                    final vx = details.primaryVelocity ?? 0;
                    if (vx < -250 && _pageIndex + 1 < _pageCount) {
                      _goToPage(_pageIndex + 1);
                    } else if (vx > 250 && _pageIndex > 0) {
                      _goToPage(_pageIndex - 1);
                    }
                  },
                  child: Center(
                    child: _error != null
                        ? Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.error_outline,
                                size: 32,
                                color: Theme.of(context).colorScheme.error,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                describeError(l10n, _error!),
                                textAlign: TextAlign.center,
                                style: TextStyle(color: _fgColor),
                              ),
                              const SizedBox(height: 8),
                              OutlinedButton(
                                onPressed: () =>
                                    _scheduleLoad(viewport, immediate: true),
                                child: Text(l10n.retry),
                              ),
                            ],
                          )
                        : page == null
                            ? const CircularProgressIndicator()
                            : Stack(
                                alignment: Alignment.center,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 8,
                                    ),
                                    child: _pageImage != null
                                        ? Semantics(
                                            image: true,
                                            label: page.text.trim().isEmpty
                                                ? null
                                                : page.text.trim(),
                                            child: _pageColorFilter != null
                                                ? ColorFiltered(
                                                    colorFilter:
                                                        _pageColorFilter!,
                                                    child: RawImage(
                                                      image: _pageImage,
                                                      fit: BoxFit.contain,
                                                    ),
                                                  )
                                                : RawImage(
                                                    image: _pageImage,
                                                    fit: BoxFit.contain,
                                                  ),
                                          )
                                        : page.text.isNotEmpty
                                            ? SingleChildScrollView(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 12,
                                                  vertical: 8,
                                                ),
                                                child: SelectableText(
                                                  page.text,
                                                  style: TextStyle(
                                                    color: _fgColor,
                                                    fontSize: _fontSize,
                                                    height: 1.6,
                                                  ),
                                                ),
                                              )
                                            : const SizedBox.shrink(),
                                  ),
                                  if (_loading)
                                    const Positioned(
                                      top: 12,
                                      right: 16,
                                      child: SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                  ),
                ),
              ),
              // Bottom page controls
              Material(
                color: _theme == EpubTheme.dark
                    ? const Color(0xFF242529)
                    : _bgColor,
                elevation: 0.5,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          key: const ValueKey('epub-prev-page'),
                          tooltip: l10n.previousPage,
                          icon: Icon(
                            Icons.chevron_left,
                            color: _pageIndex > 0
                                ? _fgColor
                                : _fgColor.withValues(alpha: 0.3),
                          ),
                          onPressed: _pageIndex > 0
                              ? () => _goToPage(_pageIndex - 1)
                              : null,
                        ),
                        Expanded(
                          child: Center(
                            child: Text(
                              '${_pageIndex + 1} / $_pageCount',
                              key: const ValueKey('epub-page-indicator'),
                              style: TextStyle(
                                color: _fgColor,
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          key: const ValueKey('epub-next-page'),
                          tooltip: l10n.nextPage,
                          icon: Icon(
                            Icons.chevron_right,
                            color: _pageIndex + 1 < _pageCount
                                ? _fgColor
                                : _fgColor.withValues(alpha: 0.3),
                          ),
                          onPressed: _pageIndex + 1 < _pageCount
                              ? () => _goToPage(_pageIndex + 1)
                              : null,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
