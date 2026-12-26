import '../l10n.dart';

/// `IDR 1,240,000.50` in English, `Rp1.240.000,50` in Indonesian.
String formatMoney(double amount, String currency) {
  final trimmedCurrency = currency.trim();
  if (!amount.isFinite) {
    return trimmedCurrency.isNotEmpty ? '$trimmedCurrency 0' : '0';
  }
  final isNegative = amount < 0;
  final absVal = amount.abs();
  final isWhole = (absVal - absVal.truncateToDouble()).abs() < 0.005;
  final raw = isWhole ? absVal.round().toString() : absVal.toStringAsFixed(2);
  final parts = raw.split('.');
  final intPart = parts[0];
  final buffer = StringBuffer();
  for (var i = 0; i < intPart.length; i++) {
    final remaining = intPart.length - i;
    if (i > 0 && remaining % 3 == 0) {
      buffer.write(tr(',', '.'));
    }
    buffer.write(intPart[i]);
  }
  final formatted = parts.length > 1 ? '$buffer${tr('.', ',')}${parts[1]}' : '$buffer';
  final prefix = isNegative ? '-' : '';
  if (trimmedCurrency == 'IDR' && appLanguage.value == AppLanguage.id) {
    return '${prefix}Rp$formatted';
  }
  return trimmedCurrency.isNotEmpty
      ? '$prefix$trimmedCurrency $formatted'
      : '$prefix$formatted';
}

String formatFinanceNumber(dynamic raw, String currency) {
  final parsed = raw is num
      ? raw.toDouble()
      : double.tryParse(raw?.toString() ?? '');
  if (parsed == null || !parsed.isFinite) {
    return raw?.toString() ?? '';
  }
  return formatMoney(parsed, currency);
}
