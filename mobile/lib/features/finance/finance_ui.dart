import 'package:flutter/material.dart';

import '../../core/theme.dart';

const walletTypes = <String, String>{
  'cash': 'Cash',
  'bank': 'Bank',
  'ewallet': 'E-wallet',
  'savings': 'Savings',
  'investment': 'Investment',
  'other': 'Other',
};

const walletIcons = <String, IconData>{
  'wallet': Icons.account_balance_wallet_outlined,
  'cash': Icons.payments_outlined,
  'bank': Icons.account_balance_outlined,
  'card': Icons.credit_card_outlined,
  'phone': Icons.phone_android_outlined,
  'savings': Icons.savings_outlined,
  'investment': Icons.trending_up,
  'business': Icons.storefront_outlined,
};

const walletColors = <String>[
  '#2563EB',
  '#0D9488',
  '#16A34A',
  '#CA8A04',
  '#EA580C',
  '#DC2626',
  '#DB2777',
  '#7C3AED',
];

const categoryPickerIcons = <String, IconData>{
  'category': Icons.category_outlined,
  'restaurant': Icons.restaurant_outlined,
  'transport': Icons.directions_bus_outlined,
  'bills': Icons.receipt_long_outlined,
  'shopping': Icons.shopping_bag_outlined,
  'health': Icons.favorite_outline,
  'entertainment': Icons.movie_outlined,
  'salary': Icons.payments_outlined,
  'pets': Icons.pets_outlined,
  'home': Icons.home_outlined,
  'coffee': Icons.coffee_outlined,
  'travel': Icons.flight_outlined,
  'education': Icons.school_outlined,
  'gift': Icons.card_giftcard_outlined,
  'fitness': Icons.fitness_center_outlined,
  'subscriptions': Icons.subscriptions_outlined,
  'work': Icons.work_outline,
  'savings': Icons.savings_outlined,
};

const _categoryIcons = <String, IconData>{
  ...categoryPickerIcons,
  'food': Icons.restaurant_outlined,
  // Names the server gives its built-in categories.
  'directions_car': Icons.directions_bus_outlined,
  'receipt_long': Icons.receipt_long_outlined,
  'shopping_bag': Icons.shopping_bag_outlined,
  'medical_services': Icons.favorite_outline,
  'movie': Icons.movie_outlined,
  'payments': Icons.payments_outlined,
};

IconData walletIconData(String name) =>
    walletIcons[name] ?? Icons.account_balance_wallet_outlined;

IconData categoryIconData(String name) =>
    _categoryIcons[name] ?? Icons.category_outlined;

Color apiColor(String hex, Color fallback) {
  if (hex.length != 7 || !hex.startsWith('#')) {
    return fallback;
  }
  final value = int.tryParse(hex.substring(1), radix: 16);
  return value == null ? fallback : Color(0xFF000000 | value);
}

/// Readable foreground for a background taken from the API.
Color onApiColor(Color background) =>
    ThemeData.estimateBrightnessForColor(background) == Brightness.dark
    ? JarvisTokens.light.bgSurface
    : JarvisTokens.light.textPrimary;

/// Parses `1500`, `1,500`, or `1500.50`. Returns `null` for anything else.
double? parseAmount(String input) {
  final text = input.trim();
  final pattern = RegExp(r'^-?(\d+|\d{1,3}(,\d{3})+)(\.\d{1,2})?$');
  if (!pattern.hasMatch(text)) {
    return null;
  }
  final value = double.tryParse(text.replaceAll(',', ''));
  if (value == null || value.abs() >= 1e12) {
    return null;
  }
  return value;
}

Future<T?> showFinanceSheet<T>(BuildContext context, WidgetBuilder builder) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: context.jarvis.bgSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(JarvisRadii.card),
      ),
    ),
    builder: builder,
  );
}

class SheetBody extends StatelessWidget {
  const SheetBody({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(JarvisSpacing.topBarHorizontal),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: JarvisSpacing.sectionGap),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}

class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: JarvisSpacing.sectionGap, bottom: 4),
      child: Text(text, style: Theme.of(context).textTheme.labelMedium),
    );
  }
}

class ErrorText extends StatelessWidget {
  const ErrorText(this.message, {super.key});

  final String? message;

  @override
  Widget build(BuildContext context) {
    final text = message;
    if (text == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: JarvisSpacing.sectionGap),
      child: Semantics(
        liveRegion: true,
        child: Text(
          text,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: context.jarvis.semanticDanger),
        ),
      ),
    );
  }
}

class OptionChip extends StatelessWidget {
  const OptionChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
    this.icon,
    this.iconColor,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;
  final IconData? icon;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return ChoiceChip(
      avatar: icon == null
          ? null
          : Icon(icon, size: 18, color: iconColor ?? tokens.textSecondary),
      label: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 180),
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      selected: selected,
      showCheckmark: false,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      backgroundColor: tokens.bgSurface,
      selectedColor: tokens.brandAccentContainer,
      labelStyle: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: selected ? tokens.brandOnAccentContainer : tokens.textPrimary,
      ),
      side: BorderSide(
        color: selected ? tokens.brandAccent : tokens.borderStrong,
      ),
      onSelected: (_) => onSelected(),
    );
  }
}
