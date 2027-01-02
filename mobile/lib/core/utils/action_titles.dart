import '../l10n.dart';
import '../models/achievements.dart';
import '../models/event_item.dart';
import '../../features/achievements/achievement_labels.dart';
import '../../features/classes/class_labels.dart';
import '../../features/habits/habit_labels.dart';
import '../../features/tasks/task_labels.dart';
import '../../features/tasks/tasks_format.dart';
import '../../features/workouts/workout_labels.dart';
import 'action_changes.dart';
import 'currency_formatter.dart';
import 'moods.dart';

String _text(Object? value) => value?.toString().trim() ?? '';

String _day(Object? value) {
  final day = DateTime.tryParse(_text(value));
  return day == null ? '' : formatShortDay(day);
}

/// What the assistant did, or wants to do, in the words of the feature. Null
/// for other actions.
String? featureActionTitle(String actionType, Map<String, dynamic> payload) {
  final currency = _text(payload['currency']);
  String money(String key) => formatFinanceNumber(payload[key], currency);
  final person = _text(payload['debt_person'] ?? payload['person']);
  final isBorrowed =
      (payload['debt_direction'] ?? payload['direction']) == 'borrowed';
  switch (actionType) {
    // Actions of older versions do not name what they are about.
    case 'update_task' when _text(payload['task_title']).isNotEmpty:
      final title = _text(payload['task_title']);
      return tr('Change task “$title”', 'Ubah tugas “$title”');
    case 'delete_task' when _text(payload['task_title']).isNotEmpty:
      final title = _text(payload['task_title']);
      return tr('Delete task “$title”', 'Hapus tugas “$title”');
    case 'delete_reminder' when _text(payload['reminder_title']).isNotEmpty:
      final title = _text(payload['reminder_title']);
      return tr('Delete reminder “$title”', 'Hapus pengingat “$title”');
    case 'delete_memory' when _text(payload['memory_text']).isNotEmpty:
      final text = _text(payload['memory_text']);
      return tr('Forget “$text”', 'Lupakan “$text”');
    case 'delete_transaction'
        when _text(payload['transaction_name']).isNotEmpty:
      final name = _text(payload['transaction_name']);
      return tr('Delete transaction “$name”', 'Hapus transaksi “$name”');
    case 'save_memory':
      return tr('Keep in Memory', 'Simpan ke Ingatan');
    case 'create_debt':
      return isBorrowed
          ? tr(
              'You owe $person ${money('amount')}',
              'Anda berutang ${money('amount')} ke $person',
            )
          : tr(
              '$person owes you ${money('amount')}',
              '$person berutang ${money('amount')} ke Anda',
            );
    case 'record_debt_payment':
      return isBorrowed
          ? tr(
              'You paid $person back ${money('amount')}',
              'Anda membayar ${money('amount')} ke $person',
            )
          : tr(
              '$person paid back ${money('amount')}',
              '$person membayar ${money('amount')}',
            );
    case 'split_bill':
      final shares = payload['shares'];
      final people = (shares is List ? shares.length : 0) + 1;
      final title = _text(payload['title']);
      return tr(
        '$title, ${money('total')} split by $people',
        '$title, ${money('total')} dibagi $people',
      );
    case 'delete_debt':
      return tr('Delete the debt of $person', 'Hapus utang $person');
    case 'log_water':
      final glasses = (payload['glasses'] as num?)?.toInt() ?? 1;
      return tr(
        '$glasses ${glasses == 1 ? 'glass' : 'glasses'} of water',
        '$glasses gelas air',
      );
    case 'log_sleep':
      return tr(
        'Asleep ${_text(payload['start'])} – ${_text(payload['end'])}',
        'Tidur ${_text(payload['start'])} – ${_text(payload['end'])}'
            .replaceAll(':', '.'),
      );
    case 'log_weight':
      return tr(
        'Weight ${_text(payload['kg'])} kg',
        'Berat ${_text(payload['kg']).replaceFirst('.', ',')} kg',
      );
    case 'write_journal':
      final day = _day(payload['day']);
      return day.isEmpty
          ? tr('Journal of today', 'Jurnal hari ini')
          : tr('Journal of $day', 'Jurnal $day');
    case 'create_subscription':
      final name = _text(payload['name']);
      return tr('$name, ${money('amount')}', '$name, ${money('amount')}');
    case 'mark_subscription':
      final name = _text(payload['subscription_name']);
      return switch (payload['action']) {
        'paid' => tr(
          '$name paid, ${money('amount')}',
          '$name dibayar, ${money('amount')}',
        ),
        'skipped' => tr('Skip $name once', 'Lewati $name sekali'),
        'paused' => tr('Pause $name', 'Jeda $name'),
        'resumed' => tr('Continue $name', 'Lanjutkan $name'),
        _ => tr('$name is still used', '$name masih dipakai'),
      };
    case 'record_workout':
      return tr(
        'Training: ${_text(payload['workout_name'])}',
        'Latihan: ${_text(payload['workout_name'])}',
      );
    case 'create_workout':
      final name = _text(payload['name']);
      return tr('New workout “$name”', 'Latihan baru “$name”');
    case 'update_workout':
      final name = _text(payload['workout_name']);
      return tr('Change workout “$name”', 'Ubah latihan “$name”');
    case 'delete_workout':
      final name = _text(payload['workout_name']);
      return tr('Delete workout “$name”', 'Hapus latihan “$name”');
    case 'set_exercise_load':
      final name = _text(payload['exercise_name']);
      return tr('Load of “$name”', 'Beban “$name”');
    case 'create_habit':
      final name = _text(payload['name']);
      return tr('New habit “$name”', 'Kebiasaan baru “$name”');
    case 'mark_habit' when _text(payload['habit_name']).isNotEmpty:
      final name = _text(payload['habit_name']);
      return payload['done'] == false
          ? tr('Untick habit “$name”', 'Hapus centang kebiasaan “$name”')
          : tr('Tick habit “$name”', 'Centang kebiasaan “$name”');
    case 'update_habit':
      final name = _text(payload['habit_name']);
      return tr('Change habit “$name”', 'Ubah kebiasaan “$name”');
    case 'delete_habit':
      final name = _text(payload['habit_name']);
      return tr('Delete habit “$name”', 'Hapus kebiasaan “$name”');
    case 'add_events':
      final events = _maps(payload['events']);
      return events.length == 1
          ? tr(
              'Activity “${_text(events.first['title'])}”',
              'Kegiatan “${_text(events.first['title'])}”',
            )
          : tr(
              'Add ${events.length} activities',
              'Tambah ${events.length} kegiatan',
            );
    case 'update_event':
      final name = _text(payload['event_title']);
      return tr('Change activity “$name”', 'Ubah kegiatan “$name”');
    case 'delete_event':
      final name = _text(payload['event_title']);
      return tr('Delete activity “$name”', 'Hapus kegiatan “$name”');
    case 'add_classes':
      final classes = payload['classes'];
      final count = classes is List ? classes.length : 0;
      final semester = _text(payload['semester']);
      return [
        tr('Add ${classCount(count)}', 'Tambah ${classCount(count)}'),
        if (semester.isNotEmpty) semester,
      ].join(', ');
    case 'update_class':
      final name = _text(payload['class_course']);
      return tr('Change class “$name”', 'Ubah kelas “$name”');
    case 'delete_class':
      final name = _text(payload['class_course']);
      return tr('Delete class “$name”', 'Hapus kelas “$name”');
    case 'update_transaction':
      final name = _text(payload['transaction_name']);
      return name.isEmpty
          ? tr('Change transaction', 'Ubah transaksi')
          : tr('Change “$name”', 'Ubah “$name”');
    case 'update_reminder':
      final title = _text(payload['reminder_title']);
      return tr('Change reminder “$title”', 'Ubah pengingat “$title”');
    case 'update_debt':
      return tr('Change the debt of $person', 'Ubah utang $person');
    case 'update_subscription':
      final name = _text(payload['subscription_name']);
      return tr('Change subscription “$name”', 'Ubah langganan “$name”');
    case 'delete_subscription':
      final name = _text(payload['subscription_name']);
      return tr('Delete subscription “$name”', 'Hapus langganan “$name”');
    case 'update_card':
      return tr('Change a flash card', 'Ubah kartu hafalan');
    case 'delete_card':
      return tr('Delete a flash card', 'Hapus kartu hafalan');
    case 'update_card_deck':
      final name = _text(payload['deck_name']);
      return tr('Change deck “$name”', 'Ubah dek “$name”');
    case 'delete_card_deck':
      final name = _text(payload['deck_name']);
      return tr('Delete deck “$name”', 'Hapus dek “$name”');
    case 'set_grade_target':
      final average = _text(payload['average']);
      final shown = average.replaceFirst('.', tr('.', ','));
      return average.isEmpty
          ? tr('Take away the grade target', 'Hapus target IPK')
          : tr('Grade target $shown', 'Target IPK $shown');
    case 'delete_grade':
      final course = _text(payload['grade_course']);
      return tr('Delete the grade of $course', 'Hapus nilai $course');
    case 'delete_journal':
      final day = _day(payload['day']);
      return tr('Delete the journal of $day', 'Hapus jurnal $day');
    case 'delete_sleep':
      final day = _day(payload['day']);
      return tr('Delete the sleep of $day', 'Hapus catatan tidur $day');
    case 'delete_weight':
      final day = _day(payload['day']);
      return tr('Delete the weight of $day', 'Hapus catatan berat $day');
    case 'start_focus' when payload['minutes'] is num:
      final minutes = (payload['minutes'] as num).toInt();
      return tr(
        'Focus for $minutes ${minutes == 1 ? 'minute' : 'minutes'}',
        'Fokus $minutes menit',
      );
    case 'create_own_goal':
      final name = _text(payload['name']);
      return tr('New goal “$name”', 'Target baru “$name”');
    case 'update_own_goal':
      final name = _text(payload['goal_name']);
      return tr('Change goal “$name”', 'Ubah target “$name”');
    case 'delete_own_goal':
      final name = _text(payload['goal_name']);
      return tr('Delete goal “$name”', 'Hapus target “$name”');
    case 'control_focus':
      final isBreak = payload['kind'] == 'break';
      return switch (payload['action']) {
        'pause' =>
          isBreak
              ? tr('Pause the break', 'Jeda istirahat')
              : tr('Pause the focus', 'Jeda fokus'),
        'resume' =>
          isBreak
              ? tr('Go on with the break', 'Lanjutkan istirahat')
              : tr('Go on with the focus', 'Lanjutkan fokus'),
        _ =>
          isBreak
              ? tr('Stop the break', 'Hentikan istirahat')
              : tr('Stop the focus', 'Hentikan fokus'),
      };
  }
  return null;
}

Iterable<Map<dynamic, dynamic>> _maps(Object? value) =>
    value is List ? value.whereType<Map<dynamic, dynamic>>() : const [];

/// When an activity is, such as `5 Jan, 14:00–15:00, every week`.
String _eventTime(
  Object? day,
  Object? start,
  Object? end, {
  Object? endDay,
  Object? repeat,
  Object? every,
}) {
  final last = _text(endDay);
  return [
    // One that ends past midnight still counts for its first day.
    last.isEmpty || last == _text(day) || _text(start).isNotEmpty
        ? _day(day)
        : '${_day(day)}–${_day(last)}',
    _text(start).isEmpty
        ? tr('all day', 'seharian')
        : '${formatRemindTime(_text(start))}–${formatRemindTime(_text(end))}',
    if (repeat != null)
      eventRepeatLabel(_text(repeat), (every as num?)?.toInt() ?? 1),
  ].join(', ');
}

String _eventLine(Map<dynamic, dynamic> item, {required bool isOnly}) {
  final minutes = (item['remind_minutes'] as num?)?.toInt();
  final time = _eventTime(
    item['day'],
    item['start_time'],
    item['end_time'],
    endDay: item['end_day'],
    repeat: item['repeat'],
    every: item['repeat_every'],
  );
  return [
    isOnly ? time : '${_text(item['title'])}: $time',
    if (_day(item['repeat_until']) case final until when until.isNotEmpty)
      tr('until $until', 'sampai $until'),
    if (_text(item['place']) case final place when place.isNotEmpty) place,
    if (_text(item['note']) case final note when note.isNotEmpty) note,
    if (minutes != null)
      tr(
        'reminder: ${formatClassReminder(minutes)}',
        'pengingat: ${formatClassReminder(minutes)}',
      ),
  ].join(', ');
}

String _classLine(Map<dynamic, dynamic> item) {
  final minutes = (item['remind_minutes'] as num?)?.toInt();
  final place = _text(item['place']);
  final note = _text(item['note']);
  return [
    '${_text(item['course'])}: ${weekdaysText(item['weekdays'])} '
        '${formatRemindTime(_text(item['start_time']))}–'
        '${formatRemindTime(_text(item['end_time']))}',
    if (place.isNotEmpty) place,
    if (note.isNotEmpty) note,
    if (minutes != null)
      tr(
        'reminder: ${formatClassReminder(minutes)}',
        'pengingat: ${formatClassReminder(minutes)}',
      ),
  ].join(', ');
}

List<String> _taskLines(String actionType, Map<String, dynamic> payload) {
  final parent = _text(payload['parent_title']);
  final due = DateTime.tryParse(_text(payload['due_at']));
  final isChange = actionType == 'update_task';
  final title = _text(payload['title']);
  return [
    if (parent.isNotEmpty) tr('Step of “$parent”', 'Langkah dari “$parent”'),
    if (isChange && parent.isEmpty && payload['parent_task_id'] == '')
      tr('No longer a step', 'Bukan langkah lagi'),
    if (isChange && title.isNotEmpty) tr('Title: $title', 'Judul: $title'),
    if (due != null)
      tr(
        'Due ${formatRelativeDateTime(due)}',
        'Tenggat ${formatRelativeDateTime(due)}',
      )
    else if (isChange &&
        payload.containsKey('due_at') &&
        _text(payload['due_at']).isEmpty)
      tr('Without a due date', 'Tanpa tenggat'),
    if (isChange && _text(payload['status']).isNotEmpty)
      taskStatusLabel(_text(payload['status'])),
    if (isChange && _text(payload['priority']).isNotEmpty)
      tr(
        'Priority: ${taskPriorityLabel(_text(payload['priority']))}',
        'Prioritas: ${taskPriorityLabel(_text(payload['priority']))}',
      ),
    if (isChange) _text(payload['description']),
  ];
}

/// What a goal of the user changes, one line for each field.
List<String> _goalChanges(Map<String, dynamic> payload) {
  final before = payload['before'];
  if (before is! Map) {
    return const [];
  }
  String shown(String field, Object? value) {
    if (_text(value).isEmpty) {
      return field == 'start_date'
          ? tr('the beginning', 'awal')
          : tr('none', 'tidak ada');
    }
    return switch (field) {
      'kind' => switch (GoalKind.parse(value)) {
        final kind? => goalKindName(kind),
        null => _text(value),
      },
      'start_date' || 'deadline' => _day(value),
      _ => _text(value),
    };
  }

  return [
    for (final MapEntry(:key, :value) in before.entries)
      if (key == 'habit_id')
        // The habit is shown by its name; that of before is not sent.
        if (_text(payload['habit_name']).isNotEmpty)
          tr(
            'Habit: ${_text(payload['habit_name'])}',
            'Kebiasaan: ${_text(payload['habit_name'])}',
          )
        else
          ''
      else
        '${switch (key) {
          'name' => tr('Name', 'Nama'),
          'kind' => tr('Counts', 'Yang dihitung'),
          'target' => tr('Number', 'Jumlah'),
          'category' => tr('Category', 'Kategori'),
          'start_date' => tr('Counted from', 'Dihitung sejak'),
          'deadline' => tr('Deadline', 'Tenggat'),
          _ => '$key',
        }}: ${shown('$key', value)} → ${shown('$key', payload['$key'])}',
  ];
}

/// What such an action holds, a line for each thing. Null for others.
List<String>? _featureLines(String actionType, Map<String, dynamic> payload) {
  String remind() {
    final time = _text(payload['remind_time']);
    return time.isEmpty
        ? ''
        : tr(
            ', reminder at ${formatRemindTime(time)}',
            ', pengingat ${formatRemindTime(time)}',
          );
  }

  switch (actionType) {
    case 'create_task' || 'update_task':
      return _taskLines(actionType, payload);
    case 'delete_task' when payload['step_count'] is int:
      final count = payload['step_count'];
      return [
        payload['with_steps'] == true
            ? tr('With its $count steps', 'Beserta $count langkahnya')
            : tr(
                'Its $count steps stay as tasks',
                '$count langkahnya tetap ada sebagai tugas',
              ),
        if (_text(payload['reason']) case final reason when reason.isNotEmpty)
          tr('Reason: $reason', 'Alasan: $reason'),
      ];
    case 'record_workout':
      return [
        _day(payload['day']),
        for (final item in _maps(payload['exercises'])) exerciseText(item),
        _text(payload['note']),
      ];
    case 'create_workout':
      return [
        '${weekdaysText(payload['weekdays'])}${remind()}',
        if (payload['warm_up'] case final List<dynamic> moves
            when moves.isNotEmpty)
          '${tr('Warm-up', 'Pemanasan')}: ${movesText(moves)}',
        for (final item in _maps(payload['exercises'])) exerciseText(item),
        if (payload['cool_down'] case final List<dynamic> moves
            when moves.isNotEmpty)
          '${tr('Cool-down', 'Pendinginan')}: ${movesText(moves)}',
      ];
    case 'update_workout':
      return [
        ...changedFields(payload),
        for (final item in _maps(payload['exercises']))
          item['is_added'] == true
              ? tr('New: ${exerciseText(item)}', 'Baru: ${exerciseText(item)}')
              : tr(
                  'Target: ${exerciseText(item)}',
                  'Target: ${exerciseText(item)}',
                ),
        for (final item in _maps(payload['removed_exercises']))
          tr(
            'Taken out: ${_text(item['name'])}',
            'Dikeluarkan: ${_text(item['name'])}',
          ),
      ];
    case 'delete_workout':
      final exercises = (payload['exercise_count'] as num?)?.toInt() ?? 0;
      final trainings = (payload['training_count'] as num?)?.toInt() ?? 0;
      return [
        tr(
          'The plan with ${formatExerciseCount(exercises)} goes.',
          'Rencana dengan ${formatExerciseCount(exercises)} ikut hilang.',
        ),
        if (trainings > 0)
          tr(
            'What was done $trainings times stays in the history.',
            '$trainings catatan latihannya tetap ada di riwayat.',
          ),
      ];
    case 'save_memory':
      return [_text(payload['content'])];
    case 'create_reminder':
      final time = DateTime.tryParse(_text(payload['remind_at']));
      return [if (time != null) formatRelativeDateTime(time)];
    case 'create_habit':
      return [
        '${weekdaysText(payload['weekdays'])}${remind()}',
        tr('The assistant can see this habit.', 'Asisten bisa melihat ini.'),
      ];
    case 'delete_habit':
      final days = (payload['done_days'] as num?)?.toInt() ?? 0;
      return [
        days == 0
            ? tr('No day was marked yet.', 'Belum ada hari yang ditandai.')
            : tr(
                'Its history of $days ${days == 1 ? 'day' : 'days'} goes too.',
                'Riwayat $days harinya ikut hilang.',
              ),
      ];
    case 'add_events':
      final events = _maps(payload['events']);
      return [
        for (final item in events) _eventLine(item, isOnly: events.length == 1),
      ];
    case 'update_event':
      return changedFields(payload);
    case 'delete_event':
      return [
        _eventTime(
          payload['event_day'],
          payload['event_start'],
          payload['event_end'],
          repeat: payload['event_repeat'],
          every: payload['event_repeat_every'],
        ),
        if (payload['event_repeat'] != null)
          tr('All of its times go.', 'Semua pengulangannya ikut hilang.'),
        tr('Its reminder goes too.', 'Pengingatnya ikut hilang.'),
      ];
    case 'add_classes':
      return [
        for (final item in _maps(payload['classes'])) _classLine(item),
        if (_text(payload['semester']).isEmpty)
          tr('Without a semester', 'Tanpa semester'),
      ];
    case 'delete_class':
      final weekday = (payload['class_weekday'] as num?)?.toInt();
      return [
        if (weekday != null)
          '${weekdayName(weekday)} '
              '${formatRemindTime(_text(payload['class_start']))}–'
              '${formatRemindTime(_text(payload['class_end']))}',
        tr('Its reminder goes too.', 'Pengingatnya ikut hilang.'),
      ];
    case 'control_focus':
      return [_text(payload['focus_title'])];
    case 'start_focus':
      final title = _text(payload['title']);
      return [
        title.isEmpty ? _text(payload['task_title']) : title,
        _text(payload['course']),
      ];
    case 'create_own_goal':
      final kind = GoalKind.parse(payload['kind']);
      final deadline = _day(payload['deadline']);
      return [
        if (kind != null)
          '${goalSubject(kind, category: payload['category'] as String?, habit: payload['habit_name'] as String?)}'
              ': ${_text(payload['target'])}',
        payload['from_beginning'] == true
            ? tr('Counted from the beginning', 'Dihitung sejak awal')
            : tr(
                'Counted from ${_day(payload['start_date'])}',
                'Dihitung sejak ${_day(payload['start_date'])}',
              ),
        if (deadline.isNotEmpty)
          tr('Deadline $deadline', 'Tenggat $deadline'),
      ];
    case 'update_own_goal':
      return _goalChanges(payload);
    case 'delete_own_goal':
      final kind = GoalKind.parse(payload['goal_kind']);
      return [
        if (kind != null)
          '${goalKindName(kind)}: ${_text(payload['goal_target'])}',
      ];
    case 'delete_subscription':
      final payments = (payload['payment_count'] as num?)?.toInt() ?? 0;
      return [
        tr(
          'Its dates and its reminder go.',
          'Jadwal dan pengingatnya ikut hilang.',
        ),
        if (payments > 0)
          payload['delete_transactions'] == true
              ? tr(
                  '$payments recorded payments are deleted too, so the wallet '
                      'balance goes back.',
                  '$payments pembayaran yang tercatat ikut dihapus, jadi saldo '
                      'dompet kembali.',
                )
              : tr(
                  '$payments recorded payments stay in the wallets.',
                  '$payments pembayaran yang tercatat tetap ada di dompet.',
                ),
      ];
    case 'update_card':
      return [_text(payload['card_question']), ...changedFields(payload)];
    case 'delete_card':
      return [
        _text(payload['card_question']),
        if (_text(payload['card_answer']) case final answer
            when answer.isNotEmpty)
          '→ $answer',
      ];
    case 'delete_card_deck':
      final cards = (payload['card_count'] as num?)?.toInt() ?? 0;
      return [
        tr(
          'Its $cards ${cards == 1 ? 'card' : 'cards'} and what you '
              'learned of them go too.',
          '$cards kartunya dan kemajuan belajarnya ikut hilang.',
        ),
      ];
    case 'delete_grade':
      final letter = _text(payload['grade_letter']);
      final parts = (payload['component_count'] as num?)?.toInt() ?? 0;
      return [
        [
          if (letter.isNotEmpty) letter,
          if (_text(payload['semester']) case final semester
              when semester.isNotEmpty)
            semester,
        ].join(', '),
        if (parts > 0)
          tr(
            'Its $parts components go too.',
            '$parts komponen nilainya ikut hilang.',
          ),
        tr('It no longer counts for the average.', 'IPK dihitung tanpa ini.'),
      ];
    case 'delete_journal':
      return [
        tr(
          'The mood and the text of this day go.',
          'Suasana hati dan tulisan hari itu hilang.',
        ),
      ];
    case 'delete_sleep':
      return [
        if (_text(payload['start']).isNotEmpty)
          '${formatRemindTime(_text(payload['start']))}–'
              '${formatRemindTime(_text(payload['end']))}',
      ];
    case 'delete_weight':
      return [
        if (_text(payload['kg']).isNotEmpty)
          '${_text(payload['kg']).replaceFirst('.', tr('.', ','))} kg',
      ];
    case 'update_habit' ||
        'update_class' ||
        'update_transaction' ||
        'update_reminder' ||
        'update_debt' ||
        'update_subscription' ||
        'update_card_deck' ||
        'set_exercise_load' ||
        'set_grade_target':
      return changedFields(payload);
  }
  return null;
}

/// Whether a card shows all of it, as the user approves every line.
bool showsWholeAction(String actionType) =>
    _featureLines(actionType, const {}) != null;

/// What was done at once, for the strip in the chat. Null when the title says
/// it all.
String? doneActionDetail(String actionType, Map<String, dynamic> payload) =>
    showsWholeAction(actionType) && !actionType.startsWith('delete_')
    ? featureActionDetail(actionType, payload)
    : null;

/// What the card of such an action says below its title. Null for others.
String? featureActionDetail(String actionType, Map<String, dynamic> payload) {
  final lines = _featureLines(
    actionType,
    payload,
  )?.where((line) => line.isNotEmpty).join('\n');
  if (lines != null) {
    return lines.isEmpty ? null : lines;
  }
  final currency = _text(payload['currency']);
  final wallet = _text(payload['wallet_name']);
  final parts = switch (actionType) {
    'create_debt' || 'record_debt_payment' || 'split_bill' => [
      _text(payload['note']),
      if (payload['shares'] case final List shares)
        [
          for (final share in shares.whereType<Map>())
            [
              _text(share['person']),
              if (share['amount'] != null)
                formatFinanceNumber(share['amount'], currency),
            ].join(' '),
        ].join(', '),
      if (_day(payload['promised_on']) case final day when day.isNotEmpty)
        tr('promised for $day', 'janji $day'),
      if (wallet.isNotEmpty) tr('recorded in $wallet', 'dicatat di $wallet'),
    ],
    'log_sleep' || 'log_weight' => [_day(payload['day'])],
    'write_journal' => [
      if (payload['mood'] case final int mood)
        '${moodEmoji(mood)} ${moodLabel(mood)}',
      _text(payload['text']),
    ],
    'create_subscription' => [
      everyPeriod(
        _text(payload['frequency']),
        (payload['interval'] as num?)?.toInt() ?? 1,
      ),
      if (_day(payload['next_due_on']) case final day when day.isNotEmpty)
        tr('next on $day', 'berikutnya $day'),
      if (wallet.isNotEmpty) tr('from $wallet', 'dari $wallet'),
    ],
    'mark_subscription' => [
      if (payload['action'] == 'paid' || payload['action'] == 'skipped')
        if (_day(payload['due_on']) case final day when day.isNotEmpty)
          tr('the one of $day', 'tagihan $day'),
    ],
    'delete_debt' => [
      if (payload['debt_remaining'] case final num left)
        left > 0
            ? tr(
                '${formatFinanceNumber(left, currency)} is still open',
                '${formatFinanceNumber(left, currency)} belum lunas',
              )
            : tr('it is paid', 'sudah lunas'),
      if (payload['transaction_count'] case final int count when count > 0)
        payload['delete_transactions'] == true
            ? tr(
                'its $count transactions in the wallets go too',
                '$count transaksinya di dompet ikut dihapus',
              )
            : tr(
                'its $count transactions in the wallets stay',
                '$count transaksinya di dompet dibiarkan',
              ),
      _text(payload['reason']),
    ],
    _ => null,
  };
  final text = parts?.where((part) => part.isNotEmpty).join(' · ');
  return text == null || text.isEmpty ? null : text;
}
