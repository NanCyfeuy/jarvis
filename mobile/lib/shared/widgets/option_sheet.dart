import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/theme.dart';
import 'app_ui.dart';

/// Lets the user choose one of [options], given as value and label. Null when
/// the sheet was closed without a choice.
Future<T?> pickOption<T extends Object>(
  BuildContext context,
  Map<T, String> options,
  T selected,
) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final MapEntry(key: value, value: label) in options.entries)
            AppRow(
              key: Key('option_$value'),
              title: label,
              trailing: value == selected
                  ? Icon(
                      LucideIcons.check,
                      size: 20,
                      color: context.jarvis.brandAccent,
                    )
                  : null,
              keepsTrailing: true,
              onTap: () => Navigator.of(context).pop(value),
            ),
        ],
      ),
    ),
  ),
);
