import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import 'mindmap_presentation.dart';
import 'study_board_logic.dart';

/// Spotlight dimming + Active-Recall Feynman Veil layer rendered over the
/// Infinite Study Board canvas during Mindmap Presentation Mode.
class MindmapSpotlightVeilLayer extends StatelessWidget {
  const MindmapSpotlightVeilLayer({
    super.key,
    required this.page,
    required this.presentation,
    required this.canvasOffset,
    required this.scale,
    required this.viewport,
    required this.darkSurface,
  });

  final PageModel page;
  final MindmapPresentationController presentation;
  final Offset canvasOffset;
  final double scale;
  final Size viewport;
  final bool darkSurface;

  Rect _worldToScreen(Rect world) => Rect.fromLTRB(
    canvasOffset.dx + world.left * scale,
    canvasOffset.dy + world.top * scale,
    canvasOffset.dx + world.right * scale,
    canvasOffset.dy + world.bottom * scale,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final step = presentation.currentStep;
    final veiled = presentation.veiledChildIds;
    final spotlightScreen = _worldToScreen(
      presentation.currentCameraTarget.inflate(24.0),
    );

    final veilWidgets = <Widget>[];
    if (veiled.isNotEmpty) {
      for (final cid in veiled) {
        final el = page.elementById(cid);
        if (el == null) continue;
        final rect = _worldToScreen(connectorElementBounds(el));
        if (rect.right < -20 ||
            rect.left > viewport.width + 20 ||
            rect.bottom < -20 ||
            rect.top > viewport.height + 20) {
          continue;
        }
        final w = math.max(56.0, rect.width);
        final h = math.max(44.0, rect.height);
        veilWidgets.add(
          Positioned(
            left: rect.center.dx - w / 2,
            top: rect.center.dy - h / 2,
            width: w,
            height: h,
            child: Semantics(
              button: true,
              label: l10n.mindmapRevealCard,
              child: GestureDetector(
                key: ValueKey('mindmap-veil-$cid'),
                behavior: HitTestBehavior.opaque,
                onTap: () => presentation.revealChild(cid),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: darkSurface
                        ? const Color(0xFF282B33)
                        : scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: scheme.primary.withValues(alpha: 0.7),
                      width: 1.4,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: scheme.shadow.withValues(alpha: 0.14),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.visibility_outlined,
                            size: math.min(18.0, h * 0.48),
                            color: darkSurface
                                ? scheme.primaryContainer
                                : scheme.onPrimaryContainer,
                          ),
                          if (w >= 110) ...[
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                l10n.mindmapTapToRecall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: darkSurface
                                      ? scheme.primaryContainer
                                      : scheme.onPrimaryContainer,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }
    }

    return Stack(
      children: [
        // Non-blocking outer spotlight dim around active branch (O(1) evenOdd!).
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _SpotlightDimPainter(
                cutout: spotlightScreen,
                dimColor: (darkSurface ? Colors.black : const Color(0xFF1A1612))
                    .withValues(alpha: darkSurface ? 0.42 : 0.22),
              ),
            ),
          ),
        ),
        // Active-node crisp highlight border so presenter's current focus pops!
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _ActiveNodeRingPainter(
                rect: _worldToScreen(step.nodeBounds.inflate(4.0)),
                color: scheme.primary,
              ),
            ),
          ),
        ),
        ...veilWidgets,
      ],
    );
  }
}

class _SpotlightDimPainter extends CustomPainter {
  _SpotlightDimPainter({
    required this.cutout,
    required this.dimColor,
  });

  final Rect cutout;
  final Color dimColor;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = dimColor;
    if (!cutout.isFinite || cutout.isEmpty) {
      canvas.drawRect(Offset.zero & size, paint);
      return;
    }
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final mask = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(RRect.fromRectAndRadius(cutout, const Radius.circular(16)));
    canvas.drawPath(mask, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SpotlightDimPainter oldDelegate) =>
      oldDelegate.cutout != cutout || oldDelegate.dimColor != dimColor;
}

class _ActiveNodeRingPainter extends CustomPainter {
  _ActiveNodeRingPainter({required this.rect, required this.color});

  final Rect rect;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (!rect.isFinite || rect.isEmpty) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(12)),
      Paint()
        ..color = color.withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2,
    );
  }

  @override
  bool shouldRepaint(covariant _ActiveNodeRingPainter oldDelegate) =>
      oldDelegate.rect != rect || oldDelegate.color != color;
}

/// Floating Presentation & Active-Recall HUD (top breadcrumb + bottom controls).
class MindmapPresentationHud extends StatelessWidget {
  const MindmapPresentationHud({
    super.key,
    required this.presentation,
    required this.readOnly,
    this.quizBusy = false,
    required this.onPrev,
    required this.onRevealOrNext,
    required this.onToggleVeil,
    required this.onGenerateQuiz,
    required this.onExit,
  });

  final MindmapPresentationController presentation;
  final bool readOnly;
  final bool quizBusy;
  final VoidCallback onPrev;
  final VoidCallback onRevealOrNext;
  final VoidCallback onToggleVeil;
  final VoidCallback onGenerateQuiz;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final step = presentation.currentStep;
    final hasVeiled = presentation.hasUnrevealedChildren;
    final breadcrumbText = step.breadcrumb.join(' › ');

    return Stack(
      children: [
        // Top Breadcrumb & Exit pill.
        Positioned(
          top: 12,
          left: 12,
          right: 12,
          child: SafeArea(
            bottom: false,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Material(
                  key: const ValueKey('mindmap-presentation-top'),
                  color: scheme.surfaceContainerHigh.withValues(alpha: 0.96),
                  elevation: 4,
                  shape: StadiumBorder(
                    side: BorderSide(
                      color: scheme.outlineVariant.withValues(alpha: 0.6),
                      width: 0.9,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.slideshow_rounded,
                          size: 16,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            breadcrumbText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 6),
                        if (!readOnly) ...[
                          const SizedBox(width: 2),
                          IconButton(
                            key: const ValueKey('mindmap-presentation-quiz'),
                            tooltip: l10n.mindmapGenerateQuiz,
                            visualDensity: VisualDensity.compact,
                            style: IconButton.styleFrom(
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            constraints: const BoxConstraints(
                              minWidth: 40,
                              minHeight: 40,
                            ),
                            padding: EdgeInsets.zero,
                            onPressed: quizBusy ? null : onGenerateQuiz,
                            icon: quizBusy
                                ? SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: scheme.primary,
                                    ),
                                  )
                                : Icon(
                                    Icons.style_outlined,
                                    size: 19,
                                    color: scheme.primary,
                                  ),
                          ),
                        ],
                        IconButton(
                          key: const ValueKey('mindmap-presentation-exit'),
                          tooltip: l10n.close,
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints(
                            minWidth: 40,
                            minHeight: 40,
                          ),
                          padding: EdgeInsets.zero,
                          onPressed: onExit,
                          icon: const Icon(Icons.close_rounded, size: 20),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        // Bottom Walkthrough & Feynman Active-Recall Control Pill.
        Positioned(
          left: 12,
          right: 12,
          bottom: 14,
          child: SafeArea(
            top: false,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Material(
                key: const ValueKey('mindmap-presentation-hud'),
                color: scheme.surfaceContainerHigh.withValues(alpha: 0.97),
                elevation: 6,
                shadowColor: scheme.shadow.withValues(alpha: 0.25),
                shape: StadiumBorder(
                  side: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.65),
                    width: 0.9,
                  ),
                ),
                child: MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.35,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          key: const ValueKey('mindmap-presentation-prev'),
                          tooltip: l10n.mindmapPrevStep,
                          style: IconButton.styleFrom(
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          constraints: const BoxConstraints(
                            minWidth: 40,
                            minHeight: 40,
                          ),
                          padding: EdgeInsets.zero,
                          onPressed: presentation.canGoPrevious ? onPrev : null,
                          icon: const Icon(Icons.arrow_back_rounded, size: 20),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Text(
                            '${presentation.currentIndex + 1} / ${presentation.stepCount}',
                            key: const ValueKey('mindmap-presentation-progress'),
                            maxLines: 1,
                            style: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        ),
                        IconButton(
                          key: const ValueKey('mindmap-presentation-veil-toggle'),
                          tooltip: l10n.mindmapRecallMode,
                          isSelected: presentation.recallVeilEnabled,
                          style: IconButton.styleFrom(
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          constraints: const BoxConstraints(
                            minWidth: 40,
                            minHeight: 40,
                          ),
                          padding: EdgeInsets.zero,
                          onPressed: onToggleVeil,
                          icon: Icon(
                            presentation.recallVeilEnabled
                                ? Icons.psychology
                                : Icons.psychology_outlined,
                            size: 20,
                            color: presentation.recallVeilEnabled
                                ? scheme.primary
                                : null,
                          ),
                        ),
                        const SizedBox(width: 2),
                        FilledButton.tonalIcon(
                          key: const ValueKey('mindmap-presentation-next'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 36),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: (hasVeiled || presentation.canGoNext)
                              ? onRevealOrNext
                              : onExit,
                          icon: Icon(
                            hasVeiled
                                ? Icons.visibility_outlined
                                : (presentation.canGoNext
                                      ? Icons.arrow_forward_rounded
                                      : Icons.check_rounded),
                            size: 17,
                          ),
                          label: Text(
                            hasVeiled
                                ? l10n.mindmapRevealCard
                                : (presentation.canGoNext
                                      ? l10n.mindmapNextStep
                                      : l10n.done),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
