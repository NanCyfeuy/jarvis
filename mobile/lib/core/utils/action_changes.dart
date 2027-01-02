import '../../shared/symbols.dart';
import '../../features/classes/class_labels.dart';
import '../../features/habits/habit_labels.dart';
import '../../features/subscriptions/subscription_labels.dart';
import '../../features/tasks/tasks_format.dart';
import '../../features/workouts/workout_labels.dart';
import '../l10n.dart';
import '../models/event_item.dart';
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
  final isMinutes =
      unit == ExerciseUnit.seconds &&
      target is! Map &&
      amount != null &&
      amount >= 120 &&
      amount % 60 == 0;
  final result = sets == null || amount == null
      ? ''
      : isMinutes
      ? '$sets × ${amount ~/ 60} ${tr('min', 'menit')}'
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
  'icon' => tr('Icon', 'Ikon'),
  'color' => tr('Color', 'Warna'),
  'weekdays' || 'weekday' => tr('Day', 'Hari'),
  'warm_up' => tr('Warm-up', 'Pemanasan'),
  'cool_down' => tr('Cool-down', 'Pendinginan'),
  'load' => tr('Load', 'Beban'),
  'remind_time' || 'remind_minutes' => tr('Reminder', 'Pengingat'),
  'start_time' => tr('Start', 'Mulai'),
  'end_time' => tr('End', 'Selesai'),
  'day' => tr('Date', 'Tanggal'),
  'end_day' => tr('Last day', 'Hari terakhir'),
  'repeat' => tr('Repetition', 'Pengulangan'),
  'repeat_until' => tr('Repeats until', 'Berulang sampai'),
  'place' => tr('Place', 'Tempat'),
  'note' || 'notes' => tr('Note', 'Catatan'),
  'semester' => 'Semester',
  'amount' => tr('Amount', 'Jumlah'),
  'description' => tr('Description', 'Keterangan'),
  'category' => tr('Category', 'Kategori'),
  'wallet_name' => tr('Wallet', 'Dompet'),
  'tx_type' => tr('Type', 'Jenis'),
  'occurred_at' || 'remind_at' => tr('Time', 'Waktu'),
  'title' || 'question' => tr('Text', 'Teks'),
  'recurrence_rule' => tr('Repetition', 'Pengulangan'),
  'person' => tr('Who', 'Siapa'),
  'occurred_on' => tr('Date', 'Tanggal'),
  'promised_on' => tr('Promised for', 'Janji kembali'),
  'next_due_on' => tr('Next date', 'Tanggal berikutnya'),
  'frequency' => tr('Period', 'Periode'),
  'interval' => tr('Every', 'Setiap'),
  'remind_days' => tr('Reminder', 'Pengingat'),
  'answer' => tr('Answer', 'Jawaban'),
  'average' => tr('Target average', 'Target IPK'),
  'credits' => tr('In credits', 'Dalam SKS'),
  _ => field,
};

/// Only habits have a symbol that the assistant chooses.
String _symbolName(String name) {
  final symbol = symbolOf(name, SymbolKind.habit);
  return tr(symbol.en, symbol.id);
}

String _shownValue(String field, Object? value, String currency) {
  final text = _text(value);
  if (field == 'warm_up' || field == 'cool_down') {
    return movesText(value);
  }
  if (field == 'load') {
    return loadName(ExerciseLoad.of(value));
  }
  if (field == 'weekdays') {
    return weekdaysText(value);
  }
  if (field == 'remind_minutes') {
    return formatClassReminder((value as num?)?.toInt());
  }
  if (field == 'remind_days') {
    return remindLabel((value as num?)?.toInt());
  }
  if (text.isEmpty && (field == 'start_time' || field == 'end_time')) {
    return tr('all day', 'seharian');
  }
  if (text.isEmpty) {
    return tr('none', 'tidak ada');
  }
  return switch (field) {
    'icon' => _symbolName(text),
    'color' => switch (habitColorOf(text)) {
      final hue? => hueName(hue),
      null => text,
    },
    'weekday' => weekdayName((value as num).toInt()),
    'remind_time' || 'start_time' || 'end_time' => formatRemindTime(text),
    'amount' => formatFinanceNumber(value, currency),
    'category' => categoryKeyName(text),
    'tx_type' =>
      text == 'income'
          ? tr('Income', 'Pemasukan')
          : tr('Expense', 'Pengeluaran'),
    'recurrence_rule' => formatRepeat(text),
    'frequency' => everyPeriod(text, 1),
    'average' => text.replaceFirst('.', tr('.', ',')),
    'day' ||
    'end_day' ||
    'repeat_until' ||
    'occurred_on' ||
    'promised_on' ||
    'next_due_on' => switch (DateTime.tryParse(text)) {
      final day? => formatShortDay(day),
      null => text,
    },
    'occurred_at' || 'remind_at' => switch (DateTime.tryParse(text)) {
      final time? => formatRelativeDateTime(time),
      null => text,
    },
    _ => text,
  };
}

/// Fields that the user knows by another one next to them.
const _hidden = {
  'wallet_id',
  'semester_id',
  'follows_semester',
  'status',
  'repeat',
  'repeat_every',
};

/// What an action changes, one line for each field: `Amount: Rp20.000 →
/// Rp25.000`.
/// The names of the moves of a warm-up or cool-down in a payload.
String movesText(Object? moves) {
  final names = [
    if (moves is List)
      for (final move in moves.whereType<Map>()) '${move['name']}',
  ];
  return names.isEmpty ? tr('none', 'tidak ada') : names.join(', ');
}

List<String> changedFields(Map<String, dynamic> payload) {
  final before = payload['before'];
  if (before is! Map) {
    return const [];
  }
  final currency = _text(payload['currency']);
  // Both make up one line.
  final repeats =
      before.containsKey('repeat') || before.containsKey('repeat_every');
  String repeat(Map<dynamic, dynamic> values) => eventRepeatLabel(
    (values.containsKey('repeat') ? values['repeat'] : payload['event_repeat'])
        ?.toString(),
    ((values['repeat_every'] ?? payload['event_repeat_every']) as num?)
            ?.toInt() ??
        1,
  );
  return [
    if (repeats)
      '${_fieldName('repeat')}: ${repeat(before)} → ${repeat(payload)}',
    for (final MapEntry(:key, :value) in before.entries)
      if (!_hidden.contains(key))
        '${_fieldName('$key')}: '
            '${_shownValue('$key', value, currency)} → '
            '${_shownValue('$key', payload[key], currency)}',
  ];
}
