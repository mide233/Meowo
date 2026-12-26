part of 'todo_screen.dart';

class _TodoNavTile extends StatelessWidget {
  const _TodoNavTile({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.count,
    required this.selected,
    required this.height,
    required this.onTap,
    this.dotColor,
    this.trailing,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final int count;
  final bool selected;
  final double height;
  final VoidCallback onTap;
  final Color? dotColor;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: height,
      child: Material(
        color: selected
            ? scheme.primaryContainer.withValues(alpha: 0.52)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(MeowoRadius.sm),
        child: InkWell(
          borderRadius: BorderRadius.circular(MeowoRadius.sm),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                if (dotColor != null)
                  SizedBox(
                    width: MeowoIconSize.md,
                    child: Center(
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: dotColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  )
                else
                  Icon(
                    selected ? activeIcon : icon,
                    size: MeowoIconSize.sm,
                    color: selected ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeowoType.labelStyle(
                      selected ? scheme.onSurface : scheme.onSurfaceVariant,
                      weight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
                if (count > 0)
                  Text(
                    '$count',
                    style: MeowoType.captionStyle(
                      scheme.onSurfaceVariant,
                      tabularFigures: true,
                    ),
                  ),
                ?trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickOptionPill extends StatelessWidget {
  const _QuickOptionPill({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.floating = false,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final bool floating;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: active
          ? scheme.primaryContainer
          : (floating
                ? MeowoSurface.floatingTileColor(scheme)
                : MeowoSurface.blockColor(scheme)),
      borderRadius: BorderRadius.circular(MeowoRadius.pill),
      child: InkWell(
        borderRadius: BorderRadius.circular(MeowoRadius.pill),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: MeowoIconSize.xs,
                color: active
                    ? scheme.onPrimaryContainer
                    : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: MeowoType.captionStyle(
                  active ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
                  weight: active ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TodoTaskTile extends StatelessWidget {
  const _TodoTaskTile({
    super.key,
    required this.item,
    required this.today,
    required this.selected,
    this.multiSelectMode = false,
    this.multiSelected = false,
    required this.readOnly,
    required this.onTap,
    this.onLongPress,
    required this.onToggleComplete,
    required this.onToggleImportant,
    this.onOpenSourceRef,
    this.list,
    this.reorderIndex,
  });

  final TodoItemModel item;
  final String today;
  final TodoListModel? list;
  final bool selected;
  final bool multiSelectMode;
  final bool multiSelected;
  final bool readOnly;
  final int? reorderIndex;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback onToggleComplete;
  final VoidCallback onToggleImportant;
  final VoidCallback? onOpenSourceRef;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final overdue = item.isOverdue(today);
    final dueToday = item.isDueToday(today);
    final highlighted = selected || multiSelected;
    final hasMeta =
        list != null ||
        item.isInMyDay(today) ||
        item.dueDate != null ||
        item.recurrence != null ||
        item.steps.isNotEmpty ||
        item.note.trim().isNotEmpty ||
        item.sourceRef != null;

    return MeowoPressScale(
      child: Material(
        color: highlighted
            ? scheme.primaryContainer.withValues(alpha: 0.36)
            : MeowoSurface.cardColor(scheme),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MeowoRadius.md),
          side: BorderSide(
            color: highlighted
                ? scheme.primary
                : MeowoSurface.dividerColor(scheme),
            width: highlighted ? 1.4 : 0.75,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (multiSelectMode)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Icon(
                      multiSelected
                          ? Icons.check_box_rounded
                          : Icons.check_box_outline_blank_rounded,
                      size: 20,
                      color: multiSelected
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                  )
                else
                  Semantics(
                  button: true,
                  checked: item.completed,
                  label: item.title,
                  child: InkResponse(
                    radius: 20,
                    onTap: readOnly ? null : onToggleComplete,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: MeowoIconSwap(
                        child: Container(
                          key: ValueKey(item.completed),
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: item.completed
                                ? scheme.primary
                                : Colors.transparent,
                            border: Border.all(
                              color: item.completed
                                  ? scheme.primary
                                  : scheme.outline,
                              width: 1.75,
                            ),
                          ),
                          child: item.completed
                              ? Icon(
                                  Icons.check,
                                  size: 13,
                                  color: scheme.onPrimary,
                                )
                              : null,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: MeowoType.bodyStyle(
                          item.completed
                              ? scheme.onSurfaceVariant
                              : scheme.onSurface,
                          weight: FontWeight.w500,
                        ).copyWith(
                          decoration: item.completed
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                      if (hasMeta) ...[
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 3,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (list != null)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: list!.color != null
                                          ? Color(list!.color!)
                                          : scheme.primary,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    list!.name,
                                    style: MeowoType.captionStyle(
                                      scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            if (item.isInMyDay(today))
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.wb_sunny_outlined,
                                    size: 13,
                                    color: scheme.primary,
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    l10n.todoMyDay,
                                    style: MeowoType.captionStyle(
                                      scheme.primary,
                                    ),
                                  ),
                                ],
                              ),
                            if (item.dueDate != null)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.calendar_today_outlined,
                                    size: 12,
                                    color: overdue
                                        ? scheme.error
                                        : (dueToday
                                            ? scheme.primary
                                            : scheme.onSurfaceVariant),
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    dueToday
                                        ? l10n.todoDueToday
                                        : item.dueDate!,
                                    style: MeowoType.captionStyle(
                                      overdue
                                          ? scheme.error
                                          : (dueToday
                                              ? scheme.primary
                                              : scheme.onSurfaceVariant),
                                      weight: overdue
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                      tabularFigures: true,
                                    ),
                                  ),
                                ],
                              ),
                            if (item.steps.isNotEmpty)
                              Text(
                                '${item.completedStepCount}/${item.steps.length}',
                                style: MeowoType.captionStyle(
                                  scheme.onSurfaceVariant,
                                  tabularFigures: true,
                                ),
                              ),
                            if (item.recurrence != null)
                              Icon(
                                Icons.repeat_rounded,
                                size: 13,
                                color: scheme.primary,
                              ),
                            if (item.note.trim().isNotEmpty)
                              Icon(
                                Icons.notes_rounded,
                                size: 14,
                                color: scheme.onSurfaceVariant,
                              ),
                            if (item.sourceRef != null &&
                                onOpenSourceRef != null)
                              SourceRefChip(
                                sourceRef: item.sourceRef!,
                                onTap: onOpenSourceRef!,
                                compact: true,
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  tooltip: l10n.todoImportant,
                  constraints: MeowoControl.cardIconConstraints,
                  visualDensity: VisualDensity.compact,
                  onPressed: readOnly ? null : onToggleImportant,
                  icon: MeowoIconSwap(
                    child: Icon(
                      item.important ? Icons.star : Icons.star_border,
                      key: ValueKey(item.important),
                      size: MeowoIconSize.md,
                      color: item.important
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (reorderIndex != null && !multiSelectMode && !readOnly)
                  ReorderableDragStartListener(
                    index: reorderIndex!,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 8,
                      ),
                      child: Icon(
                        Icons.drag_indicator_rounded,
                        size: 18,
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.45),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

