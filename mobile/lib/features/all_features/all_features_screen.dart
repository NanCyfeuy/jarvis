import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';

enum FeatureGroup { daily, academic, money, self, results }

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

/// Everything the app can do, in groups. The user can leave out features here;
/// their data and every other way to them stay.
class AllFeaturesScreen extends StatefulWidget {
  const AllFeaturesScreen({
    super.key,
    required this.features,
    this.search,
    this.hidden = const {},
    required this.onHide,
  });

  final List<AppFeature> features;

  /// Stands above the groups, for a field that searches everything.
  final Widget? search;

  /// The ids of the features that are left out.
  final Set<String> hidden;
  final void Function(String id, {required bool isHidden}) onHide;

  @override
  State<AllFeaturesScreen> createState() => _AllFeaturesScreenState();
}

class _AllFeaturesScreenState extends State<AllFeaturesScreen> {
  bool _isChoosing = false;

  void _choose() => setState(() => _isChoosing = !_isChoosing);

  static String _groupName(FeatureGroup group) => switch (group) {
    FeatureGroup.daily => tr('Every day', 'Sehari-hari'),
    FeatureGroup.academic => tr('Academic', 'Akademik'),
    FeatureGroup.money => tr('Money', 'Uang'),
    FeatureGroup.self => tr('Yourself', 'Diri'),
    FeatureGroup.results => tr('Results', 'Hasil'),
  };

  /// Who does not study hides all of this with one touch.
  Widget _buildAcademicSwitch(TextTheme textTheme) {
    final ids = [
      for (final feature in widget.features)
        if (feature.group == FeatureGroup.academic) feature.id,
    ];
    return MergeSemantics(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _groupName(FeatureGroup.academic),
                  style: textTheme.titleSmall,
                ),
                Text(
                  tr('For school and university', 'Untuk sekolah dan kuliah'),
                  style: textTheme.bodySmall,
                ),
              ],
            ),
          ),
          Switch(
            key: const Key('features_academic'),
            value: !ids.every(widget.hidden.contains),
            onChanged: (isShown) {
              for (final id in ids) {
                if (widget.hidden.contains(id) == isShown) {
                  widget.onHide(id, isHidden: !isShown);
                }
              }
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final hidden = widget.hidden;
    final count = widget.features
        .where((feature) => hidden.contains(feature.id))
        .length;
    final features = [
      for (final feature in widget.features)
        if (_isChoosing || !hidden.contains(feature.id)) feature,
    ];
    return SubPage(
      title: tr('All features', 'Semua fitur'),
      actions: [
        IconButton(
          key: const Key('features_choose'),
          tooltip: _isChoosing
              ? tr('Done', 'Selesai')
              : tr('Choose what is shown', 'Pilih yang ditampilkan'),
          onPressed: _choose,
          icon: Icon(_isChoosing ? LucideIcons.check : LucideIcons.slidersHorizontal),
        ),
      ],
      children: [
        if (_isChoosing)
          Text(
            tr(
              'Touch a feature to hide it on this page or to show it again. '
                  'Its data stays.',
              'Sentuh fitur untuk menyembunyikannya dari halaman ini atau '
                  'menampilkannya lagi. Datanya tetap ada.',
            ),
            style: textTheme.bodySmall,
          )
        else
          ?widget.search,
        for (final group in FeatureGroup.values)
          if (features.any((feature) => feature.group == group))
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                if (_isChoosing && group == FeatureGroup.academic)
                  _buildAcademicSwitch(textTheme)
                else
                  Semantics(
                    header: true,
                    child: Text(_groupName(group), style: textTheme.titleSmall),
                  ),
                _Tiles(
                  [
                    for (final feature in features)
                      if (feature.group == group) feature,
                  ],
                  names: [for (final feature in widget.features) feature.name],
                  hidden: hidden,
                  onHide: _isChoosing ? widget.onHide : null,
                ),
              ],
            ),
        if (count > 0 && !_isChoosing)
          TextButton(
            key: const Key('features_hidden'),
            onPressed: _choose,
            child: Text(
              features.isEmpty
                  ? tr(
                      'Every feature is hidden. Choose what is shown.',
                      'Semua fitur disembunyikan. Pilih yang ditampilkan.',
                    )
                  : tr('$count hidden', '$count disembunyikan'),
              textAlign: TextAlign.center,
            ),
          ),
      ],
    );
  }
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
  const _Tiles(
    this.features, {
    required this.names,
    required this.hidden,
    this.onHide,
  });

  static const double _gap = 10;

  final List<AppFeature> features;

  /// Of all features, so that every group has the same number of columns.
  final List<String> names;
  final Set<String> hidden;

  /// Null while a touch opens the feature.
  final void Function(String id, {required bool isHidden})? onHide;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // Four side by side, and fewer when large text needs the room, so that
      // no word of a label is broken in two.
      final scaler = MediaQuery.textScalerOf(context);
      var needed = scaler.scale(64);
      for (final name in names) {
        final painter = TextPainter(
          text: TextSpan(text: name, style: _Tile.labelStyle(context)),
          textDirection: Directionality.of(context),
          textScaler: scaler,
        )..layout();
        needed = math.max(
          needed,
          painter.minIntrinsicWidth.ceilToDouble() + 2 * _Tile.side,
        );
        painter.dispose();
      }
      final columns = ((box.maxWidth + _gap) / (needed + _gap)).floor().clamp(
        1,
        4,
      );
      // Rounded down, or the last tile would not fit.
      final width = ((box.maxWidth - _gap * (columns - 1)) / columns)
          .floorToDouble();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: _gap,
        children: [
          for (var first = 0; first < features.length; first += columns)
            // The tiles of a row are as high as its highest one.
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: _gap,
                children: [
                  for (final feature in features.skip(first).take(columns))
                    SizedBox(
                      width: width,
                      child: _Tile(
                        feature,
                        isHidden: hidden.contains(feature.id),
                        onHide: onHide,
                      ),
                    ),
                ],
              ),
            ),
        ],
      );
    },
  );
}

class _Tile extends StatelessWidget {
  const _Tile(this.feature, {required this.isHidden, this.onHide});

  static const double _height = 84;

  /// Between the label and the edges of the tile.
  static const double side = 2;

  static TextStyle? labelStyle(BuildContext context) =>
      Theme.of(context).textTheme.labelMedium;

  final AppFeature feature;
  final bool isHidden;
  final void Function(String id, {required bool isHidden})? onHide;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final onHide = this.onHide;
    final tile = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: _height),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: side, vertical: 10),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 8,
          children: [
            Icon(
              feature.icon,
              size: 24,
              color: isHidden
                  ? tokens.textSecondary
                  : feature.hue.foreground(context),
            ),
            Text(
              feature.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: labelStyle(context)?.copyWith(
                color: isHidden ? tokens.textSecondary : tokens.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
    return Material(
      color: isHidden ? tokens.bgCanvas : tokens.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        side: isHidden
            ? BorderSide(color: tokens.borderSubtle)
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: onHide == null,
        toggled: onHide == null ? null : !isHidden,
        child: InkWell(
          key: Key('feature_${feature.id}'),
          onTap: onHide == null
              ? feature.open
              : () => onHide(feature.id, isHidden: !isHidden),
          child: onHide == null
              ? tile
              : Stack(
                  alignment: Alignment.center,
                  children: [
                    tile,
                    PositionedDirectional(
                      top: 6,
                      end: 6,
                      child: Icon(
                        isHidden ? LucideIcons.eyeOff : LucideIcons.eye,
                        size: 16,
                        color: isHidden
                            ? tokens.textSecondary
                            : tokens.brandAccent,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
