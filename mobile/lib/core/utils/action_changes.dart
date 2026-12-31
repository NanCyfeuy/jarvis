import '../../features/classes/class_labels.dart';
import '../../features/habits/habit_labels.dart';
import '../../features/tasks/tasks_format.dart';
import '../../features/workouts/workout_labels.dart';
import '../l10n.dart';
import '../models/finance_models.dart';
import '../models/workout_models.dart';
import 'currency_formatter.dart';

String _text(Object? value) => value?.toString().trim() ?? '';

/// Days of the week in a payload, such as `Mon, Wed`.
String weekdaysText(Object? value) {
  final days = value is List
      ? [for (final day in value.whereType<num>()) day.toInt()]
      : const <int>[];
  return days.isEmpty
      ? tr('no fixed day', 'tanpa hari tetap')
      : formatWeekdays(days);
}

/// An exercise in a payload with what was done or is planned, such as
/// `Push-up 3 × 12`.
String exerciseText(Map<dynamic, dynamic> item) {
  int? count(Object? value) => (value as num?)?.toInt();
  final unit = item['unit'] == 'seconds'
      ? ExerciseUnit.seconds
      : ExerciseUnit.reps;
  final target = item['target'];
  final sets = count(target is Map ? target['sets'] : item['sets']);
  final amount = count(target is Map ? target['min'] : item['amount']);
  final result = sets == null || amount == null
      ? ''
      : '$sets × '
            '${formatAmount(amount, max: target is Map ? count(target['max']) : null, unit: unit, perSide: item['per_side'] == true)}';
  final note = _text(item['note']);
  return [
    '${_text(item['name'])} $result'.trim(),
    if (note.isNotEmpty) note,
  ].join(', ');
}

String _fieldName(String field) => switch (field) {
  'name' || 'course' => tr('Name', 'Nama'),
  'weekdays' || 'weekday' => tr('Day', 'Hari'),
  'remind_time' || 'remind_minutes' => tr('Reminder', 'Pengingat'),
  'start_time' => tr('Start', 'Mulai'),
  'end_time' => tr('End', 'Selesai'),
  'place' => tr('Place', 'Tempat'),
  'note' || 'notes' => tr('Note', 'Catatan'),
  'semester' => 'Semester',
  'amount' => tr('Amount', 'Jumlah'),
  'description' => tr('Description', 'Keterangan'),
  'category' => tr('Category', 'Kategori'),
  'wallet_name' => tr('Wallet', 'Dompet'),
  'tx_type' => tr('Type', 'Jenis'),
  'occurred_at' => tr('Time', 'Waktu'),
  _ => field,
};

String _shownValue(String field, Object? value, String currency) {
  final text = _text(value);
  if (field == 'weekdays') {
    return weekdaysText(value);
  }
  if (field == 'remind_minutes') {
    return formatClassReminder((value as num?)?.toInt());
  }
  if (text.isEmpty) {
    return tr('none', 'tidak ada');
  }
  return switch (field) {
    'weekday' => weekdayName((value as num).toInt()),
    'remind_time' || 'start_time' || 'end_time' => formatRemindTime(text),
    'amount' => formatFinanceNumber(value, currency),
    'category' => categoryKeyName(text),
    'tx_type' =>
      text == 'income'
          ? tr('Income', 'Pemasukan')
          : tr('Expense', 'Pengeluaran'),
    'occurred_at' => switch (DateTime.tryParse(text)) {
      final time? => formatRelativeDateTime(time),
      null => text,
    },
    _ => text,
  };
}

/// Fields that the user knows by another one next to them.
const _hidden = {'wallet_id', 'semester_id', 'follows_semester'};

/// What an action changes, one line for each field: `Amount: Rp20.000 →
/// Rp25.000`.
List<String> changedFields(Map<String, dynamic> payload) {
  final before = payload['before'];
  if (before is! Map) {
    return const [];
  }
  final currency = _text(payload['currency']);
  return [
    for (final MapEntry(:key, :value) in before.entries)
      if (!_hidden.contains(key))
        '${_fieldName('$key')}: '
            '${_shownValue('$key', value, currency)} → '
            '${_shownValue('$key', payload[key], currency)}',
  ];
}
