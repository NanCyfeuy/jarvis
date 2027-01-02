import 'package:flutter/material.dart';

import '../../core/theme.dart';
import 'today_widgets.dart';

/// A tile of the start page: what it shows, and whether it takes half a row.
/// [wide] replaces [child] where a half tile gets the whole row.
typedef TileSpec = ({Object key, bool isHalf, Widget child, Widget? wide});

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
    var row = tile.wide ?? tile.child;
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

/// The heading of a tile: a small icon in its hue, the name, and a figure at
/// the other end.
class TileHeader extends StatelessWidget {
  const TileHeader({
    super.key,
    required this.icon,
    required this.hue,
    required this.label,
    this.figure,
    this.isFigureQuiet = false,
    this.countsFromZero = false,
  });

  /// Whether the figure is a count that rolls up when the page opens.
  final bool countsFromZero;

  final IconData? icon;
  final JarvisHue hue;
  final String label;
  final String? figure;
  final bool isFigureQuiet;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final figure = this.figure;
    return Padding(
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
              Flexible(child: Text(label, style: textTheme.bodySmall)),
            ],
          ),
          if (figure != null)
            RollingText(
              figure,
              fromZero: countsFromZero,
              style: textTheme.bodySmall?.copyWith(
                color: isFigureQuiet ? null : hue.foreground(context),
                fontWeight: isFigureQuiet ? null : FontWeight.w600,
              ),
            ),
        ],
      ),
    );
  }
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
    this.isFlush = false,
    this.countsFromZero = false,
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

  /// For rows that bring their own margin, so that they start where the heading
  /// does and their ripple reaches the sides.
  final bool isFlush;

  /// See [TileHeader.countsFromZero].
  final bool countsFromZero;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final label = this.label;
    final side = EdgeInsets.symmetric(horizontal: isFlush ? 0 : 12);
    return Material(
      color: context.jarvis.bgSurface,
      borderRadius: BorderRadius.circular(JarvisRadii.card),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: side.add(const EdgeInsets.symmetric(vertical: 10)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (label != null)
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: isFlush ? 12 : 0),
                  child: TileHeader(
                    icon: icon,
                    hue: hue,
                    label: label,
                    figure: figure,
                    isFigureQuiet: isFigureQuiet,
                    countsFromZero: countsFromZero,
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
