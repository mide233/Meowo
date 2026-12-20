import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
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
  bool _loading = true;
  String? _error;
  Size _lastLayoutSize = Size.zero;
  int _requestGeneration = 0;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _pageIndex = widget.controller.pageIndex;
  }

  @override
  void didUpdateWidget(covariant EpubReflowView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _pageIndex = widget.controller.pageIndex;
      _page = null;
      _lastLayoutSize = Size.zero;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _scheduleLoad(Size viewport, {bool immediate = false}) {
    final targetWidth = math.min(680.0, math.max(240.0, viewport.width - 32));
    final targetHeight = math.max(300.0, viewport.height - 136);
    final rounded = Size(
      (targetWidth / 16).round() * 16.0,
      (targetHeight / 16).round() * 16.0,
    );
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
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final result = await widget.controller.repository.getEpubReflowPage(
        widget.controller.documentId,
        pageIndex: _pageIndex,
        width: layoutSize.width,
        height: layoutSize.height,
        fontSize: _fontSize,
      );
      if (!mounted || gen != _requestGeneration) return;
      setState(() {
        _page = result;
        _pageIndex = result.pageIndex;
        _pageCount = math.max(1, result.pageCount);
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted || gen != _requestGeneration) return;
      setState(() {
        _loading = false;
        _error = error.toString();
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

  void _adjustFontSize(double delta) {
    final next = (_fontSize + delta).clamp(10.0, 28.0);
    if (next == _fontSize) return;
    setState(() => _fontSize = next);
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

  ColorFilter? get _svgColorFilter => switch (_theme) {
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

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(constraints.maxWidth, constraints.maxHeight);
        if (_lastLayoutSize == Size.zero ||
            (viewport.width - 32 - _lastLayoutSize.width).abs() > 32 ||
            (viewport.height - 136 - _lastLayoutSize.height).abs() > 48) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _scheduleLoad(viewport);
          });
        }
        final page = _page;
        return ColoredBox(
          key: const ValueKey('epub-reflow-view'),
          color: _bgColor,
          child: Column(
            children: [
              // Compact typography & theme bar
              Material(
                color: _theme == EpubTheme.dark
                    ? const Color(0xFF242529)
                    : _bgColor,
                elevation: 0.5,
                child: SafeArea(
                  bottom: false,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: Row(
                      key: const ValueKey('epub-reflow-controls'),
                      children: [
                        TextButton.icon(
                          key: const ValueKey('epub-exit-reflow'),
                          onPressed: widget.onExitReflow,
                          icon: Icon(
                            Icons.edit_note_outlined,
                            size: 18,
                            color: _fgColor,
                          ),
                          label: Text(
                            l10n.epubFixedMode,
                            style: TextStyle(color: _fgColor, fontSize: 13),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          key: const ValueKey('epub-font-decrease'),
                          tooltip: '${l10n.fontSize} -',
                          icon: Icon(Icons.text_decrease, color: _fgColor),
                          onPressed: _fontSize > 10
                              ? () => _adjustFontSize(-2)
                              : null,
                        ),
                        Text(
                          '${_fontSize.round()} pt',
                          key: const ValueKey('epub-font-size-label'),
                          style: TextStyle(
                            color: _fgColor,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        IconButton(
                          key: const ValueKey('epub-font-increase'),
                          tooltip: '${l10n.fontSize} +',
                          icon: Icon(Icons.text_increase, color: _fgColor),
                          onPressed: _fontSize < 28
                              ? () => _adjustFontSize(2)
                              : null,
                        ),
                        const SizedBox(width: 8),
                        for (final entry in <(EpubTheme, Color, String)>[
                          (
                            EpubTheme.paper,
                            const Color(0xFFFFFFFF),
                            l10n.epubThemePaper,
                          ),
                          (
                            EpubTheme.sepia,
                            const Color(0xFFF6EFE0),
                            l10n.epubThemeSepia,
                          ),
                          (
                            EpubTheme.mint,
                            const Color(0xFFE5F1E3),
                            l10n.epubThemeMint,
                          ),
                          (
                            EpubTheme.dark,
                            const Color(0xFF1A1B1E),
                            l10n.epubThemeDark,
                          ),
                        ])
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: Tooltip(
                              message: entry.$3,
                              child: InkResponse(
                                key: ValueKey('epub-theme-${entry.$1.name}'),
                                radius: 16,
                                onTap: () => setState(() => _theme = entry.$1),
                                child: Container(
                                  width: 24,
                                  height: 24,
                                  decoration: BoxDecoration(
                                    color: entry.$2,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: _theme == entry.$1
                                          ? Theme.of(context).colorScheme.primary
                                          : const Color(0xFF9E9A92),
                                      width: _theme == entry.$1 ? 2.2 : 1,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if ((page?.text.trim().isNotEmpty ?? false)) ...[
                          const SizedBox(width: 6),
                          IconButton(
                            key: const ValueKey('epub-copy-text'),
                            tooltip: l10n.copy,
                            icon: Icon(
                              Icons.copy_outlined,
                              size: 18,
                              color: _fgColor,
                            ),
                            onPressed: _copyPageText,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              // Main reflowed SVG page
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
                                l10n.errorPageLoadFailed,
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
                                    child: ColorFiltered(
                                      colorFilter: _svgColorFilter ??
                                          const ColorFilter.mode(
                                            Colors.transparent,
                                            BlendMode.dst,
                                          ),
                                      child: SvgPicture.string(
                                        page.svg,
                                        fit: BoxFit.contain,
                                      ),
                                    ),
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
                          icon: Icon(Icons.chevron_left, color: _fgColor),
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
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          key: const ValueKey('epub-next-page'),
                          tooltip: l10n.nextPage,
                          icon: Icon(Icons.chevron_right, color: _fgColor),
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
