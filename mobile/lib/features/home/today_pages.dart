import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';

/// The height of [lines] of text, so that a page is as tall as the others before
/// it is built.
double textHeight(BuildContext context, TextStyle? style, int lines) =>
    (MediaQuery.textScalerOf(context).scale(style?.fontSize ?? 14) *
                (style?.height ?? 1.5))
            .ceilToDouble() *
    lines;

/// Pages that are swiped sideways inside a tile, with a dot for each below.
/// They never move by themselves. One page is shown as it is, without dots.
class TilePages extends StatefulWidget {
  const TilePages({
    super.key,
    required this.count,
    required this.height,
    required this.page,
    required this.builder,
    this.onOpen,
  });

  final int count;

  /// Of one page, when there are several.
  final double height;
  final Widget Function(int index) page;

  /// What a touch on a page does, for a screen reader. Null where a page has
  /// controls of its own.
  final void Function(int index)? onOpen;

  /// Builds the tile around the pages; [shown] is the one in view.
  final Widget Function(int shown, Widget pages) builder;

  @override
  State<TilePages> createState() => _TilePagesState();
}

class _TilePagesState extends State<TilePages> {
  int _shown = 0;

  @override
  Widget build(BuildContext context) {
    final count = widget.count;
    if (count == 1) {
      return widget.builder(0, widget.page(0));
    }
    final shown = _shown.clamp(0, count - 1);
    final tokens = context.jarvis;
    return widget.builder(
      shown,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // The fixed height keeps the row from measuring what scrolls.
          SizedBox(
            height: widget.height,
            child: LayoutBuilder(
              builder: (context, box) =>
                  NotificationListener<ScrollUpdateNotification>(
                    onNotification: (scroll) {
                      final at = (scroll.metrics.pixels / box.maxWidth).round();
                      if (at != _shown) {
                        setState(() => _shown = at);
                      }
                      return true;
                    },
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      physics: const PageScrollPhysics(),
                      itemExtent: box.maxWidth,
                      // All pages are there for a screen reader, in order.
                      cacheExtent: box.maxWidth * count,
                      itemCount: count,
                      itemBuilder: (context, index) => _page(index),
                    ),
                  ),
            ),
          ),
          ExcludeSemantics(
            child: SizedBox(
              height: 12,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                spacing: 5,
                children: [
                  for (var at = 0; at < count; at++)
                    CircleAvatar(
                      radius: 3,
                      backgroundColor: at == shown
                          ? tokens.textSecondary
                          : tokens.borderSubtle,
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _page(int index) {
    final onOpen = widget.onOpen;
    final place = tr(
      '${index + 1} of ${widget.count}',
      '${index + 1} dari ${widget.count}',
    );
    final child = Semantics(
      container: true,
      explicitChildNodes: onOpen == null,
      button: onOpen == null ? null : true,
      onTap: onOpen == null ? null : () => onOpen(index),
      label: place,
      child: widget.page(index),
    );
    return onOpen == null ? child : MergeSemantics(child: child);
  }
}
