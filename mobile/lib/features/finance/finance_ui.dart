import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';

Map<String, String> get walletTypes => <String, String>{
  'cash': tr('Cash', 'Tunai'),
  'bank': tr('Bank', 'Bank'),
  'ewallet': tr('E-wallet', 'E-wallet'),
  'savings': tr('Savings', 'Tabungan'),
  'investment': tr('Investment', 'Investasi'),
  'other': tr('Other', 'Lainnya'),
};

const walletIcons = <String, IconData>{
  'wallet': LucideIcons.wallet,
  'cash': LucideIcons.banknote,
  'bank': LucideIcons.landmark,
  'card': LucideIcons.creditCard,
  'phone': LucideIcons.smartphone,
  'savings': LucideIcons.piggyBank,
  'investment': LucideIcons.trendingUp,
  'business': LucideIcons.store,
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
  'category': LucideIcons.shapes,
  'restaurant': LucideIcons.utensils,
  'transport': LucideIcons.bus,
  'bills': LucideIcons.receipt,
  'shopping': LucideIcons.shoppingBag,
  'health': LucideIcons.heartPulse,
  'entertainment': LucideIcons.clapperboard,
  'salary': LucideIcons.banknote,
  'pets': LucideIcons.pawPrint,
  'home': LucideIcons.house,
  'coffee': LucideIcons.coffee,
  'travel': LucideIcons.plane,
  'education': LucideIcons.graduationCap,
  'gift': LucideIcons.gift,
  'fitness': LucideIcons.dumbbell,
  'subscriptions': LucideIcons.tvMinimalPlay,
  'work': LucideIcons.briefcase,
  'savings': LucideIcons.piggyBank,
};

const _categoryIcons = <String, IconData>{
  ...categoryPickerIcons,
  'food': LucideIcons.utensils,
  // Names the server gives its built-in categories.
  'directions_car': LucideIcons.bus,
  'receipt_long': LucideIcons.receipt,
  'shopping_bag': LucideIcons.shoppingBag,
  'medical_services': LucideIcons.heartPulse,
  'movie': LucideIcons.clapperboard,
  'payments': LucideIcons.banknote,
};

IconData walletIconData(String name) =>
    walletIcons[name] ?? LucideIcons.wallet;

IconData categoryIconData(String name) =>
    _categoryIcons[name] ?? LucideIcons.shapes;

Color apiColor(String hex, Color fallback) {
  if (hex.length != 7 || !hex.startsWith('#')) {
    return fallback;
  }
  final value = int.tryParse(hex.substring(1), radix: 16);
  return value == null ? fallback : Color(0xFF000000 | value);
}

/// Icon on a light tint of a colour taken from the API.
class ApiBubble extends StatelessWidget {
  const ApiBubble(this.icon, this.hex, {super.key, this.size = 40});

  final IconData icon;
  final String hex;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = apiColor(hex, context.jarvis.textSecondary);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tone = HSLColor.fromColor(color);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          color.withValues(alpha: isDark ? 0.28 : 0.16),
          context.jarvis.bgSurface,
        ),
        shape: BoxShape.circle,
      ),
      child: Icon(
        icon,
        size: size / 2,
        color: tone
            .withLightness(
              isDark
                  ? tone.lightness.clamp(0.74, 1.0)
                  : tone.lightness.clamp(0.0, 0.34),
            )
            .toColor(),
      ),
    );
  }
}

/// Readable foreground for a background taken from the API.
Color onApiColor(Color background) =>
    ThemeData.estimateBrightnessForColor(background) == Brightness.dark
    ? JarvisTokens.light.bgSurface
    : JarvisTokens.light.textPrimary;

final _englishAmount = RegExp(r'^-?(\d+|\d{1,3}(,\d{3})+)(\.\d{1,2})?$');
final _indonesianAmount = RegExp(r'^-?(\d+|\d{1,3}(\.\d{3})+)(,\d{1,2})?$');

/// Parses an amount as it is written in the language of the app: `1,500.50` or
/// `1.500,50`. A form without separators of thousands works in both. Returns
/// null for anything else.
double? parseAmount(String input) {
  final text = input.trim();
  final String plain;
  if (appLanguage.value == AppLanguage.id && _indonesianAmount.hasMatch(text)) {
    plain = text.replaceAll('.', '').replaceAll(',', '.');
  } else if (_englishAmount.hasMatch(text) &&
      (appLanguage.value == AppLanguage.en || !text.contains(','))) {
    plain = text.replaceAll(',', '');
  } else {
    return null;
  }
  final value = double.tryParse(plain);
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
      shape: const StadiumBorder(),
      side: selected
          ? BorderSide.none
          : BorderSide(color: tokens.borderStrong),
      onSelected: (_) => onSelected(),
    );
  }
}

/// A day that can also be left out. Null for [onChanged] switches it off.
class TargetDateField extends StatelessWidget {
  const TargetDateField({
    super.key,
    required this.keyName,
    required this.date,
    required this.onChanged,
  });

  final String keyName;
  final DateTime? date;
  final ValueChanged<DateTime?>? onChanged;

  Future<void> _pick(BuildContext context) async {
    final initial = date ?? DateUtils.dateOnly(DateTime.now());
    final first = DateTime(2000);
    final last = DateTime(2100);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: initial.isBefore(first) ? initial : first,
      lastDate: initial.isAfter(last) ? initial : last,
    );
    if (picked != null && context.mounted) {
      onChanged?.call(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final date = this.date;
    final isOff = onChanged == null;
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            key: Key(keyName),
            onPressed: isOff ? null : () => _pick(context),
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            icon: const Icon(LucideIcons.calendar, size: 18),
            label: Text(
              date == null
                  ? tr('Choose a date', 'Pilih tanggal')
                  : MaterialLocalizations.of(context).formatShortDate(date),
            ),
          ),
        ),
        if (date != null)
          IconButton(
            key: Key('${keyName}_clear'),
            tooltip: tr('Clear target date', 'Hapus tanggal target'),
            onPressed: isOff ? null : () => onChanged!(null),
            icon: const Icon(LucideIcons.x),
          ),
      ],
    );
  }
}
