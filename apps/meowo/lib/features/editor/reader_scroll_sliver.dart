part of 'reader_scroll_view.dart';

class _ReaderMetricsSliverList extends SliverMultiBoxAdaptorWidget {
  const _ReaderMetricsSliverList({
    required super.delegate,
    required this.metrics,
  });

  final ReaderScrollMetrics metrics;

  @override
  SliverMultiBoxAdaptorElement createElement() =>
      SliverMultiBoxAdaptorElement(this);

  @override
  RenderSliverMultiBoxAdaptor createRenderObject(BuildContext context) {
    final element = context as SliverMultiBoxAdaptorElement;
    return _RenderReaderMetricsSliverList(
      childManager: element,
      metrics: metrics,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderReaderMetricsSliverList renderObject,
  ) {
    renderObject.updateMetrics(metrics);
  }

  @override
  double? estimateMaxScrollOffset(
    SliverConstraints? constraints,
    int firstIndex,
    int lastIndex,
    double leadingScrollOffset,
    double trailingScrollOffset,
  ) => metrics.contentExtent;
}

class _RenderReaderMetricsSliverList extends RenderSliverFixedExtentBoxAdaptor {
  _RenderReaderMetricsSliverList({
    required super.childManager,
    required this.metrics,
  });

  ReaderScrollMetrics metrics;

  void updateMetrics(ReaderScrollMetrics value) {
    if (identical(metrics, value)) return;
    metrics = value;
    markNeedsLayout();
  }

  @override
  double? get itemExtent => null;

  @override
  ItemExtentBuilder get itemExtentBuilder => (index, dimensions) {
    if (index < 0 || index >= metrics.pageCount) return null;
    return metrics.itemExtentFor(index);
  };

  @override
  double indexToLayoutOffset(double itemExtent, int index) =>
      metrics.itemOffsetFor(index);

  @override
  int getMinChildIndexForScrollOffset(
    double scrollOffset,
    double itemExtent,
  ) => metrics.firstItemIndexForOffset(scrollOffset);

  @override
  int getMaxChildIndexForScrollOffset(
    double scrollOffset,
    double itemExtent,
  ) => metrics.lastItemIndexForOffset(scrollOffset);

  @override
  double computeMaxScrollOffset(
    SliverConstraints constraints,
    double itemExtent,
  ) => metrics.contentExtent;
}

class _ScrollInkColorButton extends StatelessWidget {
  const _ScrollInkColorButton({required this.controller});

  final EditorController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final isHl = controller.tool == EditorTool.highlighter;
    final activeColor =
        isHl ? controller.highlighterColor : controller.penColor;
    final palette =
        isHl ? AppColors.highlighterPalette : AppColors.penPalette;
    return MeowoAnchoredMenuButton<Color>(
      key: const ValueKey('scroll-tool-color'),
      tooltip: l10n.penColor,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 180, maxWidth: 260),
      icon: Container(
        width: 18,
        height: 18,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: activeColor,
          border: Border.all(
            color: scheme.onSurface.withValues(alpha: 0.35),
            width: 1.5,
          ),
        ),
      ),
      onSelected: (color) {
        unawaited(HapticFeedback.selectionClick());
        controller.setActiveColor(color);
      },
      itemBuilder: (context) => [
        PopupMenuItem<Color>(
          enabled: false,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final color in palette)
                InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => Navigator.of(context).pop(color),
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: color,
                      border: Border.all(
                        color: color == activeColor
                            ? scheme.primary
                            : scheme.outlineVariant,
                        width: color == activeColor ? 2.4 : 1.0,
                      ),
                    ),
                    child: color == activeColor
                        ? Icon(
                            Icons.check,
                            size: 14,
                            color: color.computeLuminance() > 0.55
                                ? Colors.black87
                                : Colors.white,
                          )
                        : null,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

