import 'package:flutter/material.dart';

import '../../core/theme.dart';
import 'today_widgets.dart';

/// A tile of the start page: what it shows, and whether it takes half a row.
typedef TileSpec = ({Object key, bool isHalf, Widget child});

/// Places [tiles] in rows. Two half tiles that follow each other share one; a
/// half tile without such a neighbour takes the whole row.
List<Widget> tileRows(
  List<TileSpec> tiles, {
  required bool allWide,
  required Widget Function(Object key, int index, Widget row) wrap,
}) {
  final rows = <Widget>[];
  for (var at = 0; at < tiles.length; at++) {
    final tile = tiles[at];
    var row = tile.child;
    if (!allWide &&
        tile.isHalf &&
        at + 1 < tiles.length &&
        tiles[at + 1].isHalf) {
      row = IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Expanded(child: tile.child),
            Expanded(child: tiles[++at].child),
          ],
        ),
      );
    }
    rows.add(
      wrap(
        tile.key,
        rows.length,
        Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8), child: row),
      ),
    );
  }
  return rows;
}

/// A neutral surface with a small heading. Only the icon and the figure of it
/// have a hue.
class TodayTile extends StatelessWidget {
  const TodayTile({
    super.key,
    this.icon,
    this.hue = JarvisHue.grey,
    this.label,
    this.figure,
    this.isFigureQuiet = false,
    this.onTap,
    required this.children,
  });

  final IconData? icon;
  final JarvisHue hue;
  final String? label;

  /// Stands opposite the label.
  final String? figure;
  final bool isFigureQuiet;

  /// Null where what is in the tile takes the touches itself.
  final VoidCallback? onTap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final label = this.label;
    final figure = this.figure;
    return Material(
      color: context.jarvis.bgSurface,
      borderRadius: BorderRadius.circular(JarvisRadii.card),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (label != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  // Very large text moves the figure to its own line.
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon, size: 15, color: hue.foreground(context)),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(label, style: textTheme.bodySmall),
                          ),
                        ],
                      ),
                      if (figure != null)
                        RollingText(
                          figure,
                          style: textTheme.bodySmall?.copyWith(
                            color: isFigureQuiet
                                ? null
                                : hue.foreground(context),
                            fontWeight: isFigureQuiet ? null : FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}
