import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../app/workspace_controller.dart';
import '../features/library/workspace_health_dialog.dart';
import '../l10n/l10n.dart';
import 'controls.dart';
import 'motion.dart';
import 'surfaces.dart';
import 'tokens.dart';

/// Shared multi-select header bar used by To Do and Memos.
class MeowoSelectionHeaderBar extends StatelessWidget {
  const MeowoSelectionHeaderBar({
    super.key,
    required this.barKey,
    required this.closeKey,
    required this.selectAllKey,
    required this.hPad,
    required this.selectedCount,
    required this.allSelected,
    required this.onClose,
    required this.onToggleAll,
  });

  final Key barKey;
  final Key closeKey;
  final Key selectAllKey;
  final double hPad;
  final int selectedCount;
  final bool allSelected;
  final VoidCallback onClose;
  final VoidCallback? onToggleAll;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(hPad, 2, hPad, 6),
      child: Container(
        key: barKey,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: scheme.primaryContainer.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(MeowoRadius.md),
          border: Border.all(
            color: scheme.primary.withValues(alpha: 0.35),
            width: 0.85,
          ),
        ),
        child: Row(
          children: [
            IconButton(
              key: closeKey,
              tooltip: l10n.close,
              visualDensity: VisualDensity.compact,
              onPressed: onClose,
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                l10n.selectedCount(selectedCount),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeowoType.labelStyle(
                  scheme.onSurface,
                  weight: FontWeight.w600,
                  tabularFigures: true,
                ),
              ),
            ),
            TextButton(
              key: selectAllKey,
              onPressed: onToggleAll,
              child: Text(allSelected ? l10n.clearSelection : l10n.selectAll),
            ),
          ],
        ),
      ),
    );
  }
}
/// Persistent top tab bar slot that reveals when tabs are present.
class MeowoTopTabsReveal extends StatelessWidget {
  const MeowoTopTabsReveal({super.key, required this.topTabsBar});

  final Widget? topTabsBar;

  @override
  Widget build(BuildContext context) {
    return MeowoReveal(
      visible: topTabsBar != null,
      slideOffset: const Offset(0, -0.25),
      alignment: Alignment.topCenter,
      enterDuration: Duration.zero,
      child: topTabsBar ?? const SizedBox.shrink(),
    );
  }
}

/// Shared Meowo brand mark used consistently across Library, To Do, Memos,
/// sheets, and sidebars.
class MeowoLogo extends StatelessWidget {
  const MeowoLogo({super.key, this.size = 38});

  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      child: Icon(
        Icons.pets,
        color: scheme.onPrimaryContainer,
        size: size * 0.55,
      ),
    );
  }
}

/// Unified portrait home top bar shared across home sections.
/// When [onOpenDrawer] is null (default for portrait Todo & Memo), renders
/// without any hamburger drawer button for a clean, edge-aligned FlClash feel.
class MeowoHomeTopBar extends StatelessWidget {
  const MeowoHomeTopBar({
    super.key,
    required this.workspace,
    this.onOpenDrawer,
    this.drawerButtonKey,
    this.trailingActions = const [],
  });

  final WorkspaceController workspace;
  final VoidCallback? onOpenDrawer;
  final Key? drawerButtonKey;
  final List<Widget> trailingActions;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final compactTap = MediaQuery.sizeOf(context).width < 420;
    final btnStyle = compactTap
        ? IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap)
        : null;
    return Padding(
      padding: EdgeInsets.fromLTRB(onOpenDrawer != null ? 8 : 14, 8, 8, 2),
      child: Row(
        children: [
          if (onOpenDrawer != null) ...[
            IconButton(
              key: drawerButtonKey,
              tooltip: MaterialLocalizations.of(context).openAppDrawerTooltip,
              visualDensity: VisualDensity.compact,
              constraints: MeowoControl.toolbarIconConstraints,
              padding: EdgeInsets.zero,
              style: btnStyle,
              onPressed: onOpenDrawer,
              icon: const Icon(Icons.menu, size: MeowoIconSize.md),
            ),
            const SizedBox(width: 2),
          ],
          const MeowoLogo(size: 32),
          const SizedBox(width: 10),
          Expanded(
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.45,
              child: Text(
                l10n.appTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ),
          ...trailingActions,
          IconButton(
            tooltip: l10n.settings,
            visualDensity: VisualDensity.compact,
            constraints: MeowoControl.toolbarIconConstraints,
            padding: EdgeInsets.zero,
            style: btnStyle,
            onPressed: () => showMeowoSettingsDialog(context, workspace),
            icon: const Icon(Icons.settings_outlined, size: MeowoIconSize.md),
          ),
        ],
      ),
    );
  }
}

/// Unified read-only workspace warning strip.
class MeowoReadOnlyBanner extends StatelessWidget {
  const MeowoReadOnlyBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Icon(
              Icons.lock_outline,
              size: MeowoIconSize.xs,
              color: scheme.onTertiaryContainer,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                l10n.readOnlySessionBody,
                style: MeowoType.captionStyle(scheme.onTertiaryContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Unified bottom-sheet drag handle bar used across Todo/Memo modals.
class MeowoSheetHandle extends StatelessWidget {
  const MeowoSheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Container(
        margin: const EdgeInsets.only(top: 10, bottom: 4),
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: scheme.onSurfaceVariant.withValues(alpha: 0.28),
          borderRadius: BorderRadius.circular(MeowoRadius.pill),
        ),
      ),
    );
  }
}

/// Consistent icon + label row for [MeowoAnchoredMenuButton] entries.
class MeowoMenuRow extends StatelessWidget {
  const MeowoMenuRow({
    super.key,
    required this.icon,
    required this.label,
    this.destructive = false,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final bool destructive;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = destructive
        ? scheme.error
        : (selected ? scheme.primary : scheme.onSurface);
    final iconColor = destructive
        ? scheme.error
        : (selected ? scheme.primary : scheme.onSurfaceVariant);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: MeowoIconSize.sm, color: iconColor),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MeowoType.bodyStyle(color),
          ),
        ),
      ],
    );
  }
}

/// FlClash / Prism UI inspired adaptive sheet:
/// - On phones (`width < 680`): presents a smooth draggable bottom sheet with
///   24dp top corners and [MeowoSheetHandle].
/// - On tablets/desktop (`width >= 680`): presents a centered elevated
///   FormSheet dialog card (`maxWidth: 520`, 24dp radius).
/// Adaptive sheet preset used by list/location/documentation pickers.
Future<T?> showMeowoListSheet<T>({
  required BuildContext context,
  required Widget Function(
    BuildContext sheetContext,
    ScrollController? scrollController,
  )
  builder,
}) {
  return showMeowoAdaptiveSheet<T>(
    context: context,
    initialChildSize: 0.62,
    minChildSize: 0.38,
    maxChildSize: 0.88,
    maxDialogHeight: 540,
    builder: builder,
  );
}

Future<T?> showMeowoAdaptiveSheet<T>({
  required BuildContext context,
  required Widget Function(
    BuildContext sheetContext,
    ScrollController? scrollController,
  )
  builder,
  double initialChildSize = 0.74,
  double minChildSize = 0.42,
  double maxChildSize = 0.94,
  double maxDialogHeight = 640,
}) {
  final width = MediaQuery.sizeOf(context).width;
  if (width >= 680) {
    return showMeowoDialog<T>(
      context: context,
      builder: (dialogContext) {
        final scheme = Theme.of(dialogContext).colorScheme;
        return Dialog(
          backgroundColor: MeowoSurface.floatingColor(scheme),
          surfaceTintColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 28,
            vertical: 28,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(
              color: MeowoSurface.dividerColor(scheme),
              width: 0.85,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 520,
              maxHeight: math.min(
                maxDialogHeight,
                MediaQuery.sizeOf(dialogContext).height * 0.84,
              ),
            ),
            child: builder(dialogContext, null),
          ),
        );
      },
    );
  }

  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
      ),
      child: DraggableScrollableSheet(
        initialChildSize: initialChildSize,
        minChildSize: minChildSize,
        maxChildSize: maxChildSize,
        expand: false,
        builder: (context, scrollController) => Column(
          children: [
            const MeowoSheetHandle(),
            Expanded(child: builder(sheetContext, scrollController)),
          ],
        ),
      ),
    ),
  );
}

/// Descriptor for a destination in [MeowoFloatingNavBar].
class MeowoNavItem {
  const MeowoNavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

class _NavRepaint extends ChangeNotifier {
  void notify() => notifyListeners();
}

/// FlClash / Prism UI inspired floating pill bottom navigation bar with a
/// physics-spring sliding thumb indicator, direct horizontal drag-to-switch
/// with velocity-coupled stretch, and haptic segment ticks — built with zero
/// offscreen BackdropFilter FBOs for steady 60fps on every GPU.
/// Wide-layout sidebar shell shared by Library, To Do, and Memos: brand
/// header, scrollable navigation body, and pinned settings entry.
double paneHorizontalPadding(BuildContext context, {required bool wide}) {
  if (!wide) return 14;
  return MediaQuery.sizeOf(context).width < 960 ? 16 : 28;
}

class MeowoSheetHeader extends StatelessWidget {
  const MeowoSheetHeader({
    super.key,
    required this.title,
    required this.onClose,
    this.action,
  });

  final String title;
  final VoidCallback onClose;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(
        minHeight: MeowoControl.inspectorHeaderHeight,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 8, 0),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            ?action,
            IconButton(
              tooltip: context.l10n.close,
              constraints: MeowoControl.toolbarIconConstraints,
              icon: const Icon(Icons.close, size: MeowoIconSize.md),
              onPressed: onClose,
            ),
          ],
        ),
      ),
    );
  }
}

class MeowoWideSidebar extends StatelessWidget {
  const MeowoWideSidebar({
    super.key,
    required this.navigation,
    required this.onSettingsTap,
    this.settingsPadding = const EdgeInsets.all(10),
    this.settingsRadius = MeowoRadius.sm,
  });

  final Widget navigation;
  final VoidCallback onSettingsTap;
  final EdgeInsetsGeometry settingsPadding;
  final double settingsRadius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: MeowoSurface.chromeColor(scheme),
      child: Container(
        width: 252,
        decoration: BoxDecoration(
          border: Border(
            right: BorderSide(
              color: MeowoSurface.dividerColor(scheme),
              width: 0.8,
            ),
          ),
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 20, 14, 12),
              child: Row(
                children: [
                  const MeowoLogo(),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      context.l10n.appTitle,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: navigation),
            const Divider(height: 1),
            Padding(
              padding: settingsPadding,
              child: ListTile(
                shape: MeowoSurface.superellipse(settingsRadius),
                leading: const Icon(Icons.settings_outlined),
                title: Text(context.l10n.settings),
                dense: true,
                onTap: onSettingsTap,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MeowoFloatingNavBar extends StatefulWidget {
  const MeowoFloatingNavBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
  });

  static const double _barHeight = 56.0;
  static const double _verticalPadding = 14.0; // top: 4 + bottom: 10

  static double barHeightFor(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    return math
        .max(_barHeight, textScaler.scale(MeowoType.label) * 1.45 + 26.0)
        .clamp(_barHeight, 76.0);
  }

  static double totalHeightFor(BuildContext context) =>
      MediaQuery.paddingOf(context).bottom +
      barHeightFor(context) +
      _verticalPadding;

  final List<MeowoNavItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  State<MeowoFloatingNavBar> createState() => _MeowoFloatingNavBarState();
}

class _MeowoFloatingNavBarState extends State<MeowoFloatingNavBar>
    with SingleTickerProviderStateMixin {
  static const double _inset = 4.0;
  static const double _slideK = 320.0;
  static const double _slideC = 30.0;
  static const double _followK = 560.0;
  static const double _followC = 44.0;
  static const double _stretchK = 180.0;
  static const double _stretchC = 11.5;
  static const double _stretchGain = 8.5e-5;
  static const double _reach = 10.0;

  final _repaint = _NavRepaint();
  late final Ticker _ticker = createTicker(_tick);
  Duration _lastElapsed = Duration.zero;

  double _x = 0;
  double _vx = 0;
  double _stretch = 1.0;
  double _vstretch = 0;
  double _width = 0;
  double _slotW = 1;
  bool _rtl = false;
  bool _reduced = false;
  bool _dragging = false;
  double _grabOffset = 0;
  double _fingerX = 0;
  late int _targetIndex;
  int _lastHoverIndex = -1;

  @override
  void initState() {
    super.initState();
    _targetIndex = widget.selectedIndex;
    _lastHoverIndex = _targetIndex;
  }

  double _centerOf(int index) {
    final center = _inset + (index + 0.5) * _slotW;
    return _rtl ? _width - center : center;
  }

  double get _leftmost => _centerOf(_rtl ? widget.items.length - 1 : 0);
  double get _rightmost => _centerOf(_rtl ? 0 : widget.items.length - 1);

  int _indexAt(double x) {
    final fromStart = _rtl ? _width - x : x;
    return ((fromStart - _inset) / _slotW).floor().clamp(
      0,
      widget.items.length - 1,
    );
  }

  double get _goalX =>
      _dragging ? _fingerX : _centerOf(_targetIndex.clamp(0, widget.items.length - 1));

  @override
  void didUpdateWidget(covariant MeowoFloatingNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_dragging) return;
    if (widget.selectedIndex != _targetIndex) {
      _targetIndex = widget.selectedIndex;
      _wake();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  void _wake() {
    if (_reduced) {
      _snapToGoal();
      _repaint.notify();
    } else if (!_ticker.isActive) {
      _lastElapsed = Duration.zero;
      _ticker.start();
    }
  }

  void _snapToGoal() {
    _x = _goalX;
    _vx = 0;
    _stretch = 1.0;
    _vstretch = 0;
  }

  void _tick(Duration elapsed) {
    final dt = ((elapsed - _lastElapsed).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _lastElapsed = elapsed;
    if (dt > 0) {
      final steps = (dt / 0.004).ceil();
      final h = dt / steps;
      final k = _dragging ? _followK : _slideK;
      final c = _dragging ? _followC : _slideC;
      for (var i = 0; i < steps; i++) {
        _vx += (k * (_goalX - _x) - c * _vx) * h;
        _x += _vx * h;
        final targetStretch = 1.0 + _stretchGain * _vx.abs();
        _vstretch +=
            (_stretchK * (targetStretch - _stretch) - _stretchC * _vstretch) *
            h;
        _stretch += _vstretch * h;
      }
    }
    if ((_goalX - _x).abs() < 0.05 &&
        _vx.abs() < 0.1 &&
        (_stretch - 1.0).abs() < 0.003 &&
        _vstretch.abs() < 0.05) {
      _snapToGoal();
      _ticker.stop();
    }
    _repaint.notify();
  }

  double _effectiveBarHeight = MeowoFloatingNavBar._barHeight;

  Rect get _thumbRect {
    final stretch = _stretch.clamp(0.90, 1.16);
    final h = _effectiveBarHeight - _inset * 2;
    final w = math.max(24.0, _slotW * stretch);
    final effH = h / math.sqrt(stretch);
    return Rect.fromCenter(
      center: Offset(_x, _effectiveBarHeight / 2),
      width: w,
      height: effH,
    );
  }

  void _onDragStart(DragStartDetails details) {
    if (widget.items.length < 2) return;
    _dragging = true;
    _grabOffset = details.localPosition.dx - _x;
    _fingerX = _x;
    _lastHoverIndex = _indexAt(_x);
    _wake();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    final raw = details.localPosition.dx - _grabOffset;
    if (raw < _leftmost) {
      final over = _leftmost - raw;
      _fingerX = _leftmost - _reach * (1 - 1 / (over * 0.05 + 1));
    } else if (raw > _rightmost) {
      final over = raw - _rightmost;
      _fingerX = _rightmost + _reach * (1 - 1 / (over * 0.05 + 1));
    } else {
      _fingerX = raw;
    }
    final hovered = _indexAt(_fingerX);
    if (hovered != _lastHoverIndex) {
      _lastHoverIndex = hovered;
      unawaited(HapticFeedback.selectionClick());
    }
    _wake();
  }

  void _finishDrag(int index) {
    _dragging = false;
    final clamped = index.clamp(0, widget.items.length - 1);
    _targetIndex = clamped;
    _wake();
    if (clamped != widget.selectedIndex) {
      widget.onSelected(clamped);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isLight = scheme.brightness == Brightness.light;
    _reduced = MeowoMotion.reduce(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final count = widget.items.length;
    if (count == 0) return const SizedBox.shrink();

    final pillBg = MeowoSurface.floatingColor(
      scheme,
    ).withValues(alpha: isLight ? 0.94 : 0.92);
    final thumbBg = isLight
        ? scheme.primaryContainer
        : scheme.primaryContainer.withValues(alpha: 0.72);

    _effectiveBarHeight = MeowoFloatingNavBar.barHeightFor(context);

    return SafeArea(
      top: false,
      left: false,
      right: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
        child: Center(
          heightFactor: 1.0,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SizedBox(
              height: _effectiveBarHeight,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final slotW = math.max(1.0, (width - _inset * 2) / count);
                  if (width != _width || slotW != _slotW || rtl != _rtl) {
                    _width = width;
                    _slotW = slotW;
                    _rtl = rtl;
                    if (!_ticker.isActive && !_dragging) {
                      _x = _goalX;
                    }
                  }
                  return GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    dragStartBehavior: DragStartBehavior.down,
                    onHorizontalDragStart: _onDragStart,
                    onHorizontalDragUpdate: _onDragUpdate,
                    onHorizontalDragEnd: (_) => _finishDrag(_indexAt(_fingerX)),
                    onHorizontalDragCancel: () =>
                        _finishDrag(widget.selectedIndex),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: pillBg,
                        borderRadius: BorderRadius.circular(MeowoRadius.pill),
                        border: MeowoSurface.hairlineBorder(
                          context,
                          strong: true,
                        ),
                        boxShadow: MeowoSurface.elevatedShadows(
                          context,
                          floating: true,
                        ),
                      ),
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          ListenableBuilder(
                            listenable: _repaint,
                            builder: (context, child) => Positioned.fromRect(
                              rect: _thumbRect,
                              child: child!,
                            ),
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: thumbBg,
                                  borderRadius: BorderRadius.circular(
                                    MeowoRadius.pill,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(_inset),
                            child: Row(
                              children: [
                                for (var i = 0; i < count; i++)
                                  Expanded(
                                    child: _FloatingNavItem(
                                      item: widget.items[i],
                                      selected: i == widget.selectedIndex,
                                      onTap: () {
                                        if (i != widget.selectedIndex) {
                                          unawaited(
                                            HapticFeedback.selectionClick(),
                                          );
                                          widget.onSelected(i);
                                        }
                                      },
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FloatingNavItem extends StatelessWidget {
  const _FloatingNavItem({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final MeowoNavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = selected
        ? scheme.onPrimaryContainer
        : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      child: Material(
        color: Colors.transparent,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          splashFactory: NoSplash.splashFactory,
          highlightColor: scheme.onSurface.withValues(alpha: 0.05),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    selected ? item.selectedIcon : item.icon,
                    size: MeowoIconSize.md,
                    color: color,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: ExcludeSemantics(
                      child: Text(
                        item.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeowoType.labelStyle(
                          color,
                          weight: selected ? FontWeight.w600 : FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Widget _buildSettingsBody(
  BuildContext dialogContext,
  WorkspaceController workspace,
) {
  final l10n = dialogContext.l10n;
  final scheme = Theme.of(dialogContext).colorScheme;
  final localeCode = workspace.locale?.languageCode ?? 'system';
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        l10n.settingsLanguage,
        style: Theme.of(dialogContext).textTheme.titleSmall,
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          ChoiceChip(
            label: Text(l10n.languageSystem),
            selected: localeCode == 'system',
            onSelected: (_) => workspace.setLocale(null),
          ),
          ChoiceChip(
            label: Text(l10n.languageChinese),
            selected: localeCode == 'zh',
            onSelected: (_) => workspace.setLocale('zh'),
          ),
          ChoiceChip(
            label: Text(l10n.languageEnglish),
            selected: localeCode == 'en',
            onSelected: (_) => workspace.setLocale('en'),
          ),
        ],
      ),
      const SizedBox(height: 16),
      Text(
        l10n.settingsTheme,
        style: Theme.of(dialogContext).textTheme.titleSmall,
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          ChoiceChip(
            label: Text(l10n.themeSystem),
            selected: workspace.themeMode == ThemeMode.system,
            onSelected: (_) => workspace.setThemeMode(ThemeMode.system),
          ),
          ChoiceChip(
            label: Text(l10n.themeLight),
            selected: workspace.themeMode == ThemeMode.light,
            onSelected: (_) => workspace.setThemeMode(ThemeMode.light),
          ),
          ChoiceChip(
            label: Text(l10n.themeDark),
            selected: workspace.themeMode == ThemeMode.dark,
            onSelected: (_) => workspace.setThemeMode(ThemeMode.dark),
          ),
        ],
      ),
      const SizedBox(height: 16),
      Text(
        l10n.settingsGestures,
        style: Theme.of(dialogContext).textTheme.titleSmall,
      ),
      const SizedBox(height: 8),
      Material(
        color: scheme.brightness == Brightness.dark
            ? scheme.surfaceContainer
            : MeowoSurface.blockColor(scheme),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MeowoRadius.md),
          side: BorderSide(
            color: scheme.brightness == Brightness.light
                ? Colors.black.withValues(alpha: 0.06)
                : Colors.white.withValues(alpha: 0.09),
            width: 0.85,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile.adaptive(
                key: const ValueKey('settings-gesture-multifinger'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(l10n.multiFingerGestures),
                subtitle: Text(
                  l10n.multiFingerGesturesSubtitle,
                  style: MeowoType.captionStyle(scheme.onSurfaceVariant),
                ),
                value: workspace.multiFingerGestures,
                onChanged: workspace.setMultiFingerGestures,
              ),
              const Divider(height: 1),
              SwitchListTile.adaptive(
                key: const ValueKey('settings-gesture-quickshape'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(l10n.quickShapeGesture),
                subtitle: Text(
                  l10n.quickShapeGestureSubtitle,
                  style: MeowoType.captionStyle(scheme.onSurfaceVariant),
                ),
                value: workspace.quickShapeGesture,
                onChanged: workspace.setQuickShapeGesture,
              ),
              const Divider(height: 1),
              SwitchListTile.adaptive(
                key: const ValueKey('settings-gesture-scribble'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(l10n.scribbleToErase),
                subtitle: Text(
                  l10n.scribbleToEraseSubtitle,
                  style: MeowoType.captionStyle(scheme.onSurfaceVariant),
                ),
                value: workspace.scribbleToErase,
                onChanged: workspace.setScribbleToErase,
              ),
              const Divider(height: 1),
              SwitchListTile.adaptive(
                key: const ValueKey('settings-gesture-highlighter'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(l10n.smartStraightHighlighter),
                subtitle: Text(
                  l10n.smartStraightHighlighterSubtitle,
                  style: MeowoType.captionStyle(scheme.onSurfaceVariant),
                ),
                value: workspace.smartStraightHighlighter,
                onChanged: workspace.setSmartStraightHighlighter,
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 16),
      Text(
        l10n.settingsStorage,
        style: Theme.of(dialogContext).textTheme.titleSmall,
      ),
      const SizedBox(height: 6),
      Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: scheme.brightness == Brightness.dark
              ? scheme.surfaceContainer
              : MeowoSurface.blockColor(scheme),
          borderRadius: BorderRadius.circular(MeowoRadius.sm),
          border: MeowoSurface.hairlineBorder(dialogContext),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Text(
          workspace.libraryRoot,
          style: MeowoType.captionStyle(scheme.onSurfaceVariant),
        ),
      ),
      const SizedBox(height: 10),
      OutlinedButton.icon(
        key: const ValueKey('settings-workspace-health-btn'),
        onPressed: () => unawaited(
          showWorkspaceHealthDialog(dialogContext, workspace),
        ),
        icon: const Icon(Icons.health_and_safety_outlined, size: 18),
        label: Text(l10n.workspaceHealthTitle),
      ),
      const SizedBox(height: 12),
      Text(
        '${l10n.settingsVersion} · ${workspace.info.version}',
        style: MeowoType.captionStyle(scheme.onSurfaceVariant),
      ),
      if (workspace.readOnly) ...[
        const SizedBox(height: 14),
        Text(
          l10n.readOnlySessionBody,
          style: MeowoType.captionStyle(scheme.onSurfaceVariant),
        ),
      ],
    ],
  );
}

/// Shared Settings dialog accessible identically from Library, To Do, and Memos.
/// Opens as a smooth bottom sheet on phones and a centered dialog on tablets.
Future<void> showMeowoSettingsDialog(
  BuildContext context,
  WorkspaceController workspace,
) async {
  workspace.syncGesturePrefsFromStorage(notify: false);
  final isPhone = MediaQuery.sizeOf(context).width < 680;
  if (isPhone) {
    await showMeowoAdaptiveSheet<void>(
      context: context,
      initialChildSize: 0.86,
      minChildSize: 0.5,
      maxChildSize: 0.94,
      builder: (sheetContext, scrollController) => ListenableBuilder(
        listenable: workspace,
        builder: (sheetContext, _) {
          final l10n = sheetContext.l10n;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: MeowoDialogHeader(
                        icon: Icons.settings_outlined,
                        title: l10n.settings,
                      ),
                    ),
                    IconButton(
                      tooltip: l10n.close,
                      onPressed: () => Navigator.pop(sheetContext),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  controller: scrollController,
                  padding: EdgeInsets.fromLTRB(
                    20,
                    0,
                    20,
                    20 + MediaQuery.paddingOf(sheetContext).bottom,
                  ),
                  child: _buildSettingsBody(sheetContext, workspace),
                ),
              ),
            ],
          );
        },
      ),
    );
    return;
  }
  await showMeowoDialog<void>(
    context: context,
    builder: (dialogContext) => ListenableBuilder(
      listenable: workspace,
      builder: (dialogContext, _) {
        final l10n = dialogContext.l10n;
        return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 12),
          contentPadding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
          actionsPadding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
          title: MeowoDialogHeader(
            icon: Icons.settings_outlined,
            title: l10n.settings,
          ),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: _buildSettingsBody(dialogContext, workspace),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(l10n.close),
            ),
          ],
        );
      },
    ),
  );
}
