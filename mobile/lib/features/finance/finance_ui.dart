import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../shared/widgets/app_ui.dart';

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

IconData walletIconData(String name) => walletIcons[name] ?? LucideIcons.wallet;

IconData categoryIconData(String name) =>
    _categoryIcons[name] ?? LucideIcons.shapes;

Color apiColor(String hex, Color fallback) {
  if (hex.length != 7 || !hex.startsWith('#')) {
    return fallback;
  }
  final value = int.tryParse(hex.substring(1), radix: 16);
  return value == null ? fallback : Color(0xFF000000 | value);
}

/// A colour of the API as an icon or a mark of a chart, moved as little as it
/// needs to stand out from the page.
Color apiInk(BuildContext context, String hex) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final ground = context.jarvis.bgSurface.computeLuminance();
  var tone = HSLColor.fromColor(apiColor(hex, context.jarvis.textSecondary));
  double contrast() {
    final own = tone.toColor().computeLuminance();
    return (math.max(own, ground) + 0.05) / (math.min(own, ground) + 0.05);
  }

  while (contrast() < (isDark ? 4.5 : 3.3)) {
    final next = (tone.lightness + (isDark ? 0.02 : -0.02)).clamp(0.0, 1.0);
    if (next == tone.lightness) {
      break;
    }
    tone = tone.withLightness(next);
  }
  return tone.toColor();
}

/// Icon in a colour taken from the API.
class ApiBubble extends StatelessWidget {
  const ApiBubble(this.icon, this.hex, {super.key, this.size = 40});

  final IconData icon;
  final String hex;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size * 0.6,
    height: size,
    child: Icon(icon, size: size * 0.58, color: apiInk(context, hex)),
  );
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

/// Writes the separators of thousands while an amount in rupiah is typed. In
/// other currencies it stays as typed, because a dot may start the cents there.
class AmountFormatter extends TextInputFormatter {
  const AmountFormatter(this.currency);

  final String currency;

  static final _english = RegExp(r'^(-?)(\d+)((?:\.\d*)?)$');
  static final _indonesian = RegExp(r'^(-?)(\d+)((?:,\d*)?)$');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final separator = tr(',', '.');
    final parts = (separator == ',' ? _english : _indonesian).firstMatch(
      newValue.text.replaceAll(separator, ''),
    );
    if (currency != 'IDR' || parts == null) {
      return newValue;
    }
    final digits = parts[2]!;
    final text = StringBuffer(parts[1]!);
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) {
        text.write(separator);
      }
      text.write(digits[i]);
    }
    text.write(parts[3]);
    // The cursor stays before the same digits.
    final cursor = newValue.selection.end;
    var after = cursor < 0
        ? 0
        : newValue.text.substring(cursor).replaceAll(separator, '').length;
    var offset = text.length;
    while (after > 0) {
      offset--;
      if (text.toString()[offset] != separator) {
        after--;
      }
    }
    // Never right behind a separator, where the delete key would do nothing.
    if (offset > 0 && text.toString()[offset - 1] == separator) {
      offset--;
    }
    return TextEditingValue(
      text: text.toString(),
      selection: TextSelection.collapsed(offset: offset),
    );
  }
}

/// An amount as a form shows it, which [parseAmount] reads again.
String amountText(double amount) => formatMoney(amount, '');

Future<T?> showFinanceSheet<T>(BuildContext context, WidgetBuilder builder) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: builder,
  );
}

/// Content of a sheet. The [button] and what went wrong stay in reach below it
/// while the rest scrolls, also above the keyboard.
class SheetBody extends StatefulWidget {
  const SheetBody({
    super.key,
    required this.title,
    this.action,
    required this.children,
    this.error,
    this.button,
  });

  final String title;

  /// Stands opposite the title.
  final Widget? action;
  final List<Widget> children;
  final String? error;
  final Widget? button;

  @override
  State<SheetBody> createState() => _SheetBodyState();
}

class _SheetBodyState extends State<SheetBody> {
  /// Whether a part of the content lies behind the button.
  bool _hasMore = false;

  void _onMetrics(ScrollMetrics metrics) {
    final hasMore = metrics.axis == Axis.vertical && metrics.extentAfter > 1;
    if (metrics.axis == Axis.vertical && hasMore != _hasMore) {
      setState(() => _hasMore = hasMore);
    }
  }

  @override
  Widget build(BuildContext context) {
    final SheetBody(:title, :action, :children, :error, :button) = widget;
    final body = SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 32),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ),
                ?action,
              ],
            ),
          ),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: (notification) {
                  _onMetrics(notification.metrics);
                  return false;
                },
                child: NotificationListener<ScrollUpdateNotification>(
                  onNotification: (notification) {
                    _onMetrics(notification.metrics);
                    return false;
                  },
                  child: body,
                ),
              ),
            ),
            if (button != null || error != null)
              Divider(color: _hasMore ? null : Colors.transparent),
            if (error != null)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.2,
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                  child: ErrorText(error, top: 0),
                ),
              ),
            if (button != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: button,
              ),
          ],
        ),
      ),
    );
  }
}

/// The main button of a sheet, which says so while it stores something.
class SaveButton extends StatelessWidget {
  const SaveButton({
    super.key,
    this.isSaving = false,
    required this.onPressed,
    this.label,
  });

  final bool isSaving;
  final VoidCallback? onPressed;
  final String? label;

  @override
  Widget build(BuildContext context) => FilledButton(
    onPressed: isSaving ? null : onPressed,
    style: FilledButton.styleFrom(
      minimumSize: const Size.fromHeight(52),
      textStyle: Theme.of(context).textTheme.titleMedium,
    ),
    child: Text(
      isSaving ? tr('Saving…', 'Menyimpan…') : label ?? tr('Save', 'Simpan'),
    ),
  );
}

/// A field of a sheet: a quiet surface with its label inside.
InputDecoration sheetInput(BuildContext context, String label, {String? hint}) {
  final tokens = context.jarvis;
  final border = UnderlineInputBorder(
    borderRadius: BorderRadius.circular(JarvisRadii.input),
    borderSide: BorderSide.none,
  );
  return InputDecoration(
    labelText: label,
    hintText: hint,
    counterText: '',
    fillColor: WidgetStateColor.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? tokens.bgSurfaceRaised
          : tokens.bgSurface,
    ),
    floatingLabelStyle: WidgetStateTextStyle.resolveWith(
      (states) => TextStyle(
        color: states.contains(WidgetState.focused)
            ? tokens.brandAccent
            : tokens.textSecondary,
      ),
    ),
    contentPadding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
    border: border,
    enabledBorder: border,
    focusedBorder: border,
  );
}

/// The amount as the large figure of a sheet.
class AmountInput extends StatelessWidget {
  const AmountInput({
    super.key,
    this.fieldKey,
    required this.controller,
    required this.currency,
    this.label,
    this.autofocus = false,
  });

  final Key? fieldKey;
  final TextEditingController controller;
  final String currency;

  /// What the amount is, when the title of the sheet does not say it.
  final String? label;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final label = this.label;
    // Such as `Rp` or `USD`, as [formatMoney] writes it.
    final sign = formatMoney(0, currency).replaceAll('0', '').trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (label != null)
          ExcludeSemantics(child: Text(label, style: textTheme.bodySmall)),
        // The figure is large already.
        MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.2,
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (context, value, _) {
              final length = value.text.length;
              final style = textTheme.displaySmall?.copyWith(
                fontSize: length > 13
                    ? 28
                    : length > 10
                    ? 34
                    : 44,
                fontFeatures: const [FontFeature.tabularFigures()],
              );
              return Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    sign,
                    style: textTheme.titleLarge?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Semantics(
                      label: label ?? tr('Amount', 'Jumlah'),
                      child: TextField(
                        key: fieldKey,
                        controller: controller,
                        autofocus: autofocus,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: [AmountFormatter(currency)],
                        style: style,
                        decoration: InputDecoration(
                          hintText: '0',
                          hintStyle: style?.copyWith(
                            color: tokens.borderStrong,
                          ),
                          filled: false,
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 6,
                          ),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// How far something is. A screen reader gets it from the row around it.
class QuietBar extends StatelessWidget {
  const QuietBar({super.key, required this.part, this.color, this.height = 6});

  /// Between 0 and 1.
  final double part;
  final Color? color;
  final double height;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    // Moves from the old value to a new one, not when it first appears.
    child: TweenAnimationBuilder<double>(
      tween: Tween(end: part.clamp(0.0, 1.0)),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      builder: (context, value, _) => LinearProgressIndicator(
        value: value,
        minHeight: height,
        borderRadius: BorderRadius.circular(JarvisRadii.pill),
        backgroundColor: context.jarvis.bgSurfaceRaised,
        color: color ?? context.jarvis.brandAccent,
      ),
    ),
  );
}

/// Choices on one line, which moves sideways when they do not fit.
class ChipLine extends StatelessWidget {
  const ChipLine({super.key, required this.children, this.inset = 0});

  final List<Widget> children;

  /// The margin of the page, when the line reaches the sides of it.
  final double inset;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    clipBehavior: Clip.none,
    padding: EdgeInsets.symmetric(horizontal: inset),
    child: Row(spacing: JarvisSpacing.buttonGap, children: children),
  );
}

class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 2),
      child: Text(text, style: Theme.of(context).textTheme.bodySmall),
    );
  }
}

class ErrorText extends StatelessWidget {
  const ErrorText(this.message, {super.key, this.top = 16});

  final String? message;
  final double top;

  @override
  Widget build(BuildContext context) {
    final text = message;
    if (text == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: EdgeInsets.only(top: top),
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

/// One choice out of a group. The chosen one is solid.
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
    final icon = this.icon;
    final color = selected ? tokens.bgCanvas : tokens.textPrimary;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onSelected,
        customBorder: const StadiumBorder(),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: JarvisSpacing.minTouchTarget,
            minWidth: JarvisSpacing.minTouchTarget,
          ),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 150),
              margin: const EdgeInsets.symmetric(vertical: 4),
              constraints: const BoxConstraints(minHeight: 40),
              padding: EdgeInsets.fromLTRB(icon == null ? 16 : 12, 8, 16, 8),
              decoration: ShapeDecoration(
                color: selected ? tokens.textPrimary : tokens.bgSurfaceRaised,
                shape: const StadiumBorder(),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(
                      icon,
                      size: 18,
                      color: selected ? color : iconColor ?? color,
                    ),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: MediaQuery.textScalerOf(context).scale(200),
                      ),
                      child: Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(
                          context,
                        ).textTheme.labelLarge?.copyWith(color: color),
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

/// Icons to choose one from.
class IconChoice extends StatelessWidget {
  const IconChoice({
    super.key,
    this.keyPrefix,
    required this.icons,
    required this.selected,
    required this.color,
    required this.onSelected,
  });

  final String? keyPrefix;
  final Map<String, IconData> icons;
  final String selected;

  /// The chosen colour, which the chosen icon has.
  final String color;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return Wrap(
      children: [
        for (final entry in icons.entries)
          IconButton(
            key: keyPrefix == null ? null : Key('$keyPrefix${entry.key}'),
            tooltip: entry.key,
            isSelected: selected == entry.key,
            onPressed: () => onSelected(entry.key),
            style: IconButton.styleFrom(
              minimumSize: const Size.square(JarvisSpacing.minTouchTarget),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(JarvisRadii.input),
              ),
              backgroundColor: selected == entry.key
                  ? tokens.bgSurfaceRaised
                  : null,
              foregroundColor: selected == entry.key
                  ? apiInk(context, color)
                  : tokens.textSecondary,
            ),
            icon: Icon(entry.value, size: 22),
          ),
      ],
    );
  }
}

/// The colours that a wallet or a category can have.
class ColorChoice extends StatelessWidget {
  const ColorChoice({
    super.key,
    this.keyPrefix,
    required this.selected,
    required this.onSelected,
  });

  final String? keyPrefix;
  final String selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) => Wrap(
    children: [
      for (final (index, hex) in walletColors.indexed)
        _Swatch(
          key: keyPrefix == null ? null : Key('$keyPrefix$index'),
          label: tr('Color ${index + 1}', 'Warna ${index + 1}'),
          color: apiColor(hex, context.jarvis.brandAccent),
          isSelected: selected.toUpperCase() == hex,
          onTap: () => onSelected(hex),
        ),
    ],
  );
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    super.key,
    required this.label,
    required this.color,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: isSelected,
    label: label,
    child: InkResponse(
      onTap: onTap,
      radius: JarvisSpacing.minTouchTarget / 2,
      child: SizedBox.square(
        dimension: JarvisSpacing.minTouchTarget,
        child: Center(
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            child: isSelected
                ? Icon(LucideIcons.check, size: 18, color: onApiColor(color))
                : null,
          ),
        ),
      ),
    ),
  );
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
    return AppCard(
      children: [
        AppRow(
          key: Key(keyName),
          minHeight: 52,
          keepsTrailing: true,
          padding: EdgeInsets.fromLTRB(16, 2, date == null ? 16 : 2, 2),
          leading: Icon(
            LucideIcons.calendar,
            size: 20,
            color: context.jarvis.textSecondary,
          ),
          title: date == null
              ? tr('Choose a date', 'Pilih tanggal')
              : MaterialLocalizations.of(context).formatShortDate(date),
          onTap: isOff ? null : () => _pick(context),
          trailing: date == null
              ? null
              : IconButton(
                  key: Key('${keyName}_clear'),
                  tooltip: tr('Clear target date', 'Hapus tanggal target'),
                  onPressed: isOff ? null : () => onChanged!(null),
                  icon: const Icon(LucideIcons.x, size: 20),
                ),
        ),
      ],
    );
  }
}
