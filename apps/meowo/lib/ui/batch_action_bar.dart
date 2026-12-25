import 'package:flutter/material.dart';

import 'surfaces.dart';
import 'tokens.dart';

/// Horizontal surface that hosts batch action buttons for list selections.
class MeowoBatchActionBar extends StatelessWidget {
  const MeowoBatchActionBar({
    super.key,
    required this.barKey,
    required this.hPad,
    required this.floating,
    required this.children,
  });

  final Key barKey;
  final double hPad;
  final bool floating;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 8),
      child: Container(
        key: barKey,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: MeowoSurface.actionBarDecoration(
          context,
          scheme,
          floating: floating,
          radius: 20,
        ),
        child: MeowoHorizontalFade(
          fadeColor: floating
              ? MeowoSurface.floatingColor(scheme)
              : MeowoSurface.cardColor(scheme),
          leadingWidth: 14,
          trailingWidth: 20,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: children),
          ),
        ),
      ),
    );
  }
}

/// Compact icon-and-label action used inside [MeowoBatchActionBar].
class MeowoBatchActionButton extends StatelessWidget {
  const MeowoBatchActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.destructive = false,
    this.horizontalPadding = 12,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool destructive;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = destructive ? scheme.error : scheme.onSurface;
    return TextButton.icon(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: fg,
        padding: EdgeInsets.symmetric(
          horizontal: horizontalPadding,
          vertical: 8,
        ),
      ),
      icon: Icon(icon, size: MeowoIconSize.sm),
      label: Text(label),
    );
  }
}
