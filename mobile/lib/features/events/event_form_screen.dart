import 'dart:math';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/event_item.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/option_sheet.dart';
import '../classes/class_labels.dart';
import '../classes/time_span_card.dart';
import '../tasks/confirm_delete_dialog.dart';
import 'events_controller.dart';

/// Opens the form of [item], or an empty one for [day]. True when something
/// was changed.
Future<bool> openEventForm(
  BuildContext context,
  EventsController controller, {
  EventItem? item,
  DateTime? day,
}) async {
  // The keyboard would open again when the user comes back.
  FocusManager.instance.primaryFocus?.unfocus();
  final isChanged = await Navigator.of(context).push(
    MaterialPageRoute<bool>(
      builder: (_) =>
          EventFormScreen(controller: controller, item: item, day: day),
    ),
  );
  return isChanged ?? false;
}

/// Adds an activity, or changes [item].
class EventFormScreen extends StatefulWidget {
  const EventFormScreen({
    super.key,
    required this.controller,
    this.item,
    this.day,
    this.now,
  });

  final EventsController controller;
  final EventItem? item;

  /// Where a new one goes at first. Today without it.
  final DateTime? day;
  final DateTime Function()? now;

  @override
  State<EventFormScreen> createState() => _EventFormScreenState();
}

/// How often something repeats, as one choice.
typedef _Repeat = ({String? unit, int every});

class _EventFormScreenState extends State<EventFormScreen> {
  static const _dayMinutes = 24 * 60;
  static const _usualStart = 9 * 60;
  static const _usualLength = 60;

  /// The server takes no longer ones.
  static const _mostDays = 60;

  /// Stands for no reminder in the list of choices.
  static const _noReminder = -1;

  static const _Repeat _once = (unit: null, every: 1);
  static const List<_Repeat> _repeats = [
    _once,
    (unit: 'daily', every: 1),
    (unit: 'weekly', every: 1),
    (unit: 'weekly', every: 2),
    (unit: 'monthly', every: 1),
    (unit: 'monthly', every: 12),
  ];

  late final EventItem? _item = widget.item;
  late final TextEditingController _title = TextEditingController(
    text: _item?.title,
  );
  late final TextEditingController _place = TextEditingController(
    text: _item?.place,
  );
  late final TextEditingController _note = TextEditingController(
    text: _item?.note,
  );
  late DateTime _day = _item?.day ?? widget.day ?? _today;

  /// How many days later it ends. A time past midnight does not count.
  late int _moreDays = _item == null
      ? 0
      : daysBetween(_item.day, _item.endDay) - _nightOf(_item.start, _item.end);
  late bool _isAllDay = _item?.isAllDay ?? false;
  late int _start = _item?.start ?? _firstStart();
  late int _end = _item?.end ?? (_start + _usualLength) % _dayMinutes;
  late int? _remindMinutes = _item == null ? 30 : _item.remindMinutes;
  late _Repeat _repeat = _item == null
      ? _once
      : (unit: _item.repeat, every: _item.repeatEvery);
  late DateTime? _until = _item?.repeatUntil;
  String? _problem;
  bool _isOneTime = false;

  DateTime get _now => (widget.now ?? DateTime.now)().toLocal();
  DateTime get _today => DateUtils.dateOnly(_now);

  /// The next full hour today, and the morning of another day.
  int _firstStart() {
    final now = _now;
    return DateUtils.isSameDay(_day, now) && now.hour < 23
        ? (now.hour + 1) * 60
        : _usualStart;
  }

  static int _nightOf(int? start, int? end) =>
      start != null && end != null && end < start ? 1 : 0;

  int get _night => _isAllDay ? 0 : _nightOf(_start, _end);

  DateTime _daysLater(int days) =>
      DateTime(_day.year, _day.month, _day.day + days);

  @override
  void dispose() {
    _title.dispose();
    _place.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<DateTime?> _pickDay(
    DateTime present, {
    DateTime? first,
    DateTime? last,
  }) async {
    final earliest = first ?? DateTime(_today.year - 5);
    final picked = await showDatePicker(
      context: context,
      initialDate: present.isBefore(earliest) ? earliest : present,
      firstDate: present.isBefore(earliest) && first == null
          ? present
          : earliest,
      lastDate: last ?? DateTime(max(_today.year, present.year) + 10, 12, 31),
    );
    return mounted ? picked : null;
  }

  Future<void> _pickFirstDay() async {
    final picked = await _pickDay(_day);
    if (picked != null) {
      setState(() {
        _day = picked;
        if (_until?.isBefore(picked) ?? false) {
          _until = null;
        }
      });
    }
  }

  Future<void> _pickLastDay() async {
    final picked = await _pickDay(
      _daysLater(_moreDays),
      first: _day,
      last: _daysLater(_mostDays),
    );
    if (picked != null) {
      setState(() => _moreDays = daysBetween(_day, picked));
    }
  }

  Future<void> _pickUntil() async {
    final picked = await _pickDay(_until ?? _day, first: _day);
    if (picked != null) {
      setState(() => _until = picked);
    }
  }

  Future<int?> _pickTime(int minutes) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
    );
    return picked == null || !mounted ? null : picked.hour * 60 + picked.minute;
  }

  Future<void> _pickStart() async {
    final picked = await _pickTime(_start);
    if (picked != null) {
      setState(() {
        // The activity keeps its length.
        _end = (picked + (_end - _start)) % _dayMinutes;
        _start = picked;
      });
    }
  }

  Future<void> _pickEnd() async {
    final picked = await _pickTime(_end);
    if (picked != null) {
      setState(() => _end = picked);
    }
  }

  void _setAllDay(bool isAllDay) => setState(() {
    _isAllDay = isAllDay;
    final minutes = _remindMinutes;
    if (isAllDay && minutes != null && minutes % _dayMinutes != 0) {
      _remindMinutes = 0;
    }
  });

  String _reminderLabel(int? minutes) {
    if (!_isAllDay || minutes == null) {
      return formatClassReminder(minutes);
    }
    final at = formatClock(8, 0);
    return minutes == 0
        ? tr('On the day at $at', 'Hari itu pukul $at')
        : tr(
            '${formatClassReminder(minutes)} at $at',
            '${formatClassReminder(minutes)}, pukul $at',
          );
  }

  Future<void> _pickReminder() async {
    final own = _remindMinutes ?? _noReminder;
    final usual = _isAllDay
        ? const [_noReminder, 0, _dayMinutes]
        : const [_noReminder, 0, 10, 30, 60, 120, _dayMinutes];
    final picked = await pickOption(context, {
      for (final minutes in {...usual, own})
        minutes: _reminderLabel(minutes == _noReminder ? null : minutes),
    }, own);
    if (picked != null && mounted) {
      setState(() => _remindMinutes = picked == _noReminder ? null : picked);
    }
  }

  static String _repeatLabel(_Repeat repeat) {
    final label = eventRepeatLabel(repeat.unit, repeat.every);
    return label[0].toUpperCase() + label.substring(1);
  }

  Future<void> _pickRepeat() async {
    final picked = await pickOption(context, {
      for (final repeat in {..._repeats, _repeat}) repeat: _repeatLabel(repeat),
    }, _repeat);
    if (picked != null && mounted) {
      setState(() {
        _repeat = picked;
        if (picked.unit == null) {
          _until = null;
        }
      });
    }
  }

  static String _timeText(int minutes) =>
      '${'${minutes ~/ 60}'.padLeft(2, '0')}:'
      '${'${minutes % 60}'.padLeft(2, '0')}';

  Future<void> _save() async {
    final title = _title.text.trim();
    final problem = title.isEmpty
        ? tr('Give it a name.', 'Isi nama kegiatannya.')
        : !_isAllDay && _start == _end && _moreDays == 0
        ? tr(
            'It must end after it starts.',
            'Jam selesai harus setelah jam mulai.',
          )
        : null;
    setState(() => _problem = problem);
    if (problem != null) {
      return;
    }
    final until = _until;
    final item = _item;
    if (!await _askWhichTimes() || !mounted) {
      return;
    }
    _finish(
      await widget.controller.save({
        'title': title,
        'day': dateOnly(_day),
        'end_day': dateOnly(_daysLater(_moreDays + _night)),
        'start_time': _isAllDay ? null : _timeText(_start),
        'end_time': _isAllDay ? null : _timeText(_end),
        'place': _place.text.trim(),
        'note': _note.text.trim(),
        'remind_minutes': _remindMinutes,
        'repeat': _repeat.unit,
        'repeat_every': _repeat.every,
        'repeat_until': until == null ? null : dateOnly(until),
      }, id: item?.id),
    );
  }

  /// For a series of the calendar of the phone: this time, or all of them.
  /// False when neither was chosen.
  Future<bool> _askWhichTimes() async {
    final target = widget.controller.phoneTarget;
    if (target == null || !target.isSeries) {
      return true;
    }
    final onlyThis = await pickOption(context, {
      true: tr('Only this one', 'Hanya yang ini'),
      false: tr('The whole series', 'Seluruh rangkaian'),
    }, true);
    if (onlyThis != null) {
      target.onlyThis = onlyThis;
    }
    _isOneTime = onlyThis ?? false;
    return onlyThis != null;
  }

  Future<void> _remove(EventItem item) async {
    if (!await _askWhichTimes() || !mounted) {
      return;
    }
    final isSure = await confirmDelete(
      context,
      kind: tr('activity', 'kegiatan'),
      name: item.repeat == null || _isOneTime
          ? item.title
          : tr(
              '${item.title}, with all of its times',
              '${item.title}, beserta semua pengulangannya',
            ),
    );
    if (isSure) {
      _finish(await widget.controller.remove(item.id));
    }
  }

  void _finish(bool succeeded) {
    if (!mounted) {
      return;
    }
    if (succeeded) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _problem = widget.controller.errorMessage);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = _item;
    final target = widget.controller.phoneTarget;
    return SubPage(
      title: item == null
          ? tr('New activity', 'Kegiatan baru')
          : target != null
          ? tr('Edit event', 'Ubah acara')
          : tr('Edit activity', 'Ubah kegiatan'),
      actions: [
        if (item != null)
          IconButton(
            key: const Key('event_delete'),
            tooltip: tr('Delete', 'Hapus'),
            onPressed: () => _remove(item),
            icon: const Icon(LucideIcons.trash2, size: 22),
          ),
        const SizedBox(width: 4),
      ],
      button: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Next to the button, so that it is seen on a small screen too.
            if (_problem case final problem?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    problem,
                    key: const Key('event_problem'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: context.jarvis.semanticDanger,
                    ),
                  ),
                ),
              ),
            MainButton(
              key: const Key('event_save'),
              label: tr('Save', 'Simpan'),
              isBusy: widget.controller.isSaving,
              onPressed: _save,
            ),
          ],
        ),
      ),
      children: [
        if (target?.hasGuests ?? false)
          Text(
            tr(
              'This event has guests. They may be told about a change.',
              'Acara ini punya tamu. Mereka bisa diberi tahu soal perubahan.',
            ),
            key: const Key('event_guests'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.jarvis.semanticWarning,
            ),
          ),
        AppCard(
          title: tr('Name', 'Nama'),
          children: [
            CardField(
              key: const Key('event_title'),
              controller: _title,
              autofocus: item == null,
              maxLength: 300,
              maxLines: null,
              hint: tr('Meeting, dentist, futsal', 'Rapat, ke dokter, futsal'),
            ),
          ],
        ),
        _buildDays(),
        if (!_isAllDay) ...[
          TimeSpanCard(
            keyPrefix: 'event',
            start: _start,
            end: _end,
            onStart: _pickStart,
            onEnd: _pickEnd,
          ),
          if (_night > 0)
            Text(
              tr('Ends on the next day', 'Selesai keesokan harinya'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
        _buildValues(),
        AppCard(
          title: tr('Place', 'Tempat'),
          children: [
            CardField(
              key: const Key('event_place'),
              controller: _place,
              maxLength: 1000,
              hint: tr('Hall, a link, an address', 'Aula, tautan, alamat'),
            ),
          ],
        ),
        AppCard(
          title: tr('Note', 'Catatan'),
          children: [
            CardField(
              key: const Key('event_note'),
              controller: _note,
              maxLength: 8000,
              maxLines: null,
              hint: tr('What to bring', 'Yang perlu dibawa'),
            ),
          ],
        ),
        if (item != null && target == null) _buildSync(context, item),
      ],
    );
  }

  Widget _buildDays() => AppCard(
    children: [
      ValueRow(
        key: const Key('event_day'),
        icon: LucideIcons.calendarDays,
        label: _isAllDay
            ? tr('First day', 'Hari pertama')
            : tr('Date', 'Tanggal'),
        value: formatDay(_day, now: _now),
        onTap: _pickFirstDay,
      ),
      if (_isAllDay || _moreDays > 0)
        ValueRow(
          key: const Key('event_last_day'),
          icon: LucideIcons.calendarCheck,
          label: tr('Last day', 'Hari terakhir'),
          value: formatDay(_daysLater(_moreDays + _night), now: _now),
          onTap: _pickLastDay,
        ),
      AppRow(
        minHeight: 52,
        leading: Icon(
          LucideIcons.sun,
          size: 22,
          color: context.jarvis.textPrimary,
        ),
        title: tr('All day', 'Seharian'),
        trailing: Switch(
          key: const Key('event_all_day'),
          value: _isAllDay,
          onChanged: _setAllDay,
        ),
        keepsTrailing: true,
        onTap: () => _setAllDay(!_isAllDay),
      ),
    ],
  );

  Widget _buildValues() {
    final until = _until;
    final target = widget.controller.phoneTarget;
    return AppCard(
      children: [
        // The calendar app of the phone rings for its own events.
        if (target == null) ValueRow(
          key: const Key('event_reminder'),
          icon: LucideIcons.bell,
          label: tr('Reminder', 'Pengingat'),
          value: _reminderLabel(_remindMinutes),
          onTap: _pickReminder,
        ),
        if (target?.canRepeat ?? true) ValueRow(
          key: const Key('event_repeat'),
          icon: LucideIcons.repeat,
          label: tr('Repeats', 'Berulang'),
          value: _repeatLabel(_repeat),
          onTap: _pickRepeat,
        ),
        if (_repeat.unit != null)
          ValueRow(
            key: const Key('event_until'),
            icon: LucideIcons.calendarX,
            label: tr('Until', 'Sampai'),
            value: until == null
                ? tr('No end', 'Tanpa batas')
                : formatShortDay(until, now: _now),
            onTap: _pickUntil,
            onClear: until == null ? null : () => setState(() => _until = null),
          ),
      ],
    );
  }

  Widget _buildSync(BuildContext context, EventItem item) {
    if (item.sync == EventSync.local &&
        (widget.controller.hasReadOnlyLink?.call() ?? false)) {
      return Column(
        key: const Key('event_read_only_link'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr(
              'The calendar link is read only. Activities of $assistantName '
                  'do not go there.',
              'Tautan kalender hanya bisa dibaca. Kegiatan $assistantName '
                  'tidak masuk ke sana.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (widget.controller.onUsePhoneCalendar case final use?)
            TextButton(
              key: const Key('event_use_phone_calendar'),
              onPressed: use,
              child: Text(
                tr('Calendar of this phone', 'Kalender ponsel ini'),
              ),
            ),
        ],
      );
    }
    final (icon, text) = switch (item.sync) {
      EventSync.synced => (
        LucideIcons.cloudCheck,
        tr('Also in Google Calendar', 'Tersimpan juga di Google Calendar'),
      ),
      EventSync.waiting => (
        LucideIcons.cloudUpload,
        tr(
          'Goes to Google Calendar once there is internet',
          'Masuk ke Google Calendar begitu ada internet',
        ),
      ),
      EventSync.refused => (
        LucideIcons.cloudOff,
        tr(
          'Google Calendar refused it: ${item.syncError ?? ''}',
          'Ditolak Google Calendar: ${item.syncError ?? ''}',
        ),
      ),
      EventSync.local => (
        LucideIcons.smartphone,
        tr(
          'Kept in the app. Connect Google Calendar in the settings to have '
              'it there too.',
          'Tersimpan di aplikasi. Hubungkan Google Calendar di Pengaturan '
              'supaya masuk ke sana juga.',
        ),
      ),
    };
    return Row(
      key: const Key('event_sync'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: context.jarvis.textSecondary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.bodySmall),
        ),
      ],
    );
  }
}
