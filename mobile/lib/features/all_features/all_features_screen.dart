import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';

enum FeatureGroup { study, money, self, results }

/// One line of the table of what the app can do.
class AppFeature {
  const AppFeature({
    required this.id,
    required this.group,
    required this.icon,
    required this.hue,
    required this.name,
    required this.open,
  });

  final String id;
  final FeatureGroup group;
  final IconData icon;
  final JarvisHue hue;
  final String name;
  final VoidCallback open;
}

/// Everything the app can do, in groups.
class AllFeaturesScreen extends StatelessWidget {
  const AllFeaturesScreen({super.key, required this.features, this.search});

  final List<AppFeature> features;

  /// Stands above the groups, for a field that searches everything.
  final Widget? search;

  static String _groupName(FeatureGroup group) => switch (group) {
    FeatureGroup.study => tr('Study', 'Belajar'),
    FeatureGroup.money => tr('Money', 'Uang'),
    FeatureGroup.self => tr('Yourself', 'Diri'),
    FeatureGroup.results => tr('Results', 'Hasil'),
  };

  @override
  Widget build(BuildContext context) => SubPage(
    title: tr('All features', 'Semua fitur'),
    children: [
      ?search,
      for (final group in FeatureGroup.values)
        if (features.any((feature) => feature.group == group))
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Semantics(
                header: true,
                child: Text(
                  _groupName(group),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              _Tiles([
                for (final feature in features)
                  if (feature.group == group) feature,
              ]),
            ],
          ),
    ],
  );
}

/// Looks like the field of the search and leads to it.
class SearchBox extends StatelessWidget {
  const SearchBox({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return Material(
      color: tokens.bgSurface,
      borderRadius: BorderRadius.circular(JarvisRadii.button),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: true,
        child: InkWell(
          key: const Key('features_search'),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: JarvisSpacing.minTouchTarget,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                spacing: 12,
                children: [
                  Icon(
                    LucideIcons.search,
                    size: 20,
                    color: tokens.textSecondary,
                  ),
                  Expanded(
                    child: Text(
                      tr('Search everything', 'Cari apa saja'),
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: tokens.textSecondary,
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

class _Tiles extends StatelessWidget {
  const _Tiles(this.features);

  static const double _gap = 10;
  static const double _height = 84;

  final List<AppFeature> features;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // Four side by side, and fewer when large text needs the room.
      final needed = MediaQuery.textScalerOf(context).scale(64);
      final columns = ((box.maxWidth + _gap) / (needed + _gap)).floor().clamp(
        2,
        4,
      );
      // Rounded down, or the last tile would not fit.
      final width = ((box.maxWidth - _gap * (columns - 1)) / columns)
          .floorToDouble();
      return Wrap(
        spacing: _gap,
        runSpacing: _gap,
        children: [
          for (final feature in features)
            SizedBox(
              width: width,
              child: Material(
                color: context.jarvis.bgSurface,
                borderRadius: BorderRadius.circular(JarvisRadii.card),
                clipBehavior: Clip.antiAlias,
                child: Semantics(
                  button: true,
                  child: InkWell(
                    key: Key('feature_${feature.id}'),
                    onTap: feature.open,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: _height),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 10,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          spacing: 8,
                          children: [
                            Icon(
                              feature.icon,
                              size: 24,
                              color: feature.hue.foreground(context),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                feature.name,
                                maxLines: 1,
                                style: Theme.of(context).textTheme.labelMedium
                                    ?.copyWith(
                                      color: context.jarvis.textPrimary,
                                    ),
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
    },
  );
}
