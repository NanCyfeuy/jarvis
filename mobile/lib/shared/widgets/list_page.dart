import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/theme.dart';
import 'app_ui.dart';

/// Like [SubPage], for lists that lie on the page itself: each part is placed
/// with [PageItem], or reaches the sides of the page as an [EdgeToEdge].
class ListPage extends StatelessWidget {
  const ListPage({
    super.key,
    required this.title,
    required this.children,
    this.actions = const <Widget>[],
    this.button,
  });

  final String title;
  final List<Widget> children;
  final List<Widget> actions;

  /// Stays below the scrolling [children].
  final Widget? button;

  @override
  Widget build(BuildContext context) {
    final button = this.button;
    return Scaffold(
      appBar: SubPageBar(title: title, actions: actions),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final child in children)
                      if (child is EdgeToEdge)
                        child
                      else
                        PageItem(gap: 20, child: child),
                  ],
                ),
              ),
            ),
            if (button != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: button,
              ),
          ],
        ),
      ),
    );
  }
}

/// Part of a [ListPage] that sets its own margins.
class EdgeToEdge extends StatelessWidget {
  const EdgeToEdge({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// A period as a heading, with a button to the one before and the one after.
class PeriodBar extends StatelessWidget {
  const PeriodBar({
    super.key,
    required this.label,
    required this.previousKey,
    required this.previousLabel,
    required this.onPrevious,
    required this.nextKey,
    required this.nextLabel,
    required this.onNext,
    this.pick,
  });

  final String label;
  final Key previousKey;
  final String previousLabel;
  final VoidCallback? onPrevious;
  final Key nextKey;
  final String nextLabel;
  final VoidCallback? onNext;

  /// Takes the place of [label] where the period can be chosen.
  final Widget? pick;

  @override
  Widget build(BuildContext context) {
    // The arrows end at the margin of the page.
    const inset = 4.0;
    return Padding(
      padding: EdgeInsets.only(left: pick == null ? 16 : 4, right: inset),
      child: Row(
        children: [
          Expanded(
            child:
                pick ??
                Semantics(
                  header: true,
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
          ),
          _arrow(previousKey, previousLabel, onPrevious, isNext: false),
          _arrow(nextKey, nextLabel, onNext, isNext: true),
        ],
      ),
    );
  }

  Widget _arrow(
    Key key,
    String label,
    VoidCallback? onPressed, {
    required bool isNext,
  }) => IconButton(
    key: key,
    tooltip: label,
    onPressed: onPressed,
    constraints: const BoxConstraints(
      minWidth: JarvisSpacing.minTouchTarget,
      minHeight: JarvisSpacing.minTouchTarget,
    ),
    icon: Icon(isNext ? LucideIcons.chevronRight : LucideIcons.chevronLeft),
  );
}

/// A number that matters, over what it stands for.
class Fact extends StatelessWidget {
  const Fact(
    this.value,
    this.label, {
    super.key,
    this.detail,
    this.isLead = false,
  });

  final String value;
  final String label;
  final String? detail;

  /// Whether the page starts with it.
  final bool isLead;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final detail = this.detail;
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: (isLead ? textTheme.headlineSmall : textTheme.titleLarge)
                  ?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
            ),
          ),
          Text(label, style: textTheme.bodySmall),
          if (detail != null) Text(detail, style: textTheme.bodySmall),
        ],
      ),
    );
  }
}
