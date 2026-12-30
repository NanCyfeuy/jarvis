import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'confirm_delete_dialog.dart';
import 'reminder_row.dart';
import 'tasks_controller.dart';
import 'tasks_format.dart';

enum _TimePreset { in15m, in1h, tomorrowMorning, custom }

/// Creates a reminder, or edits [reminder] when one is given.
class ReminderFormSheet extends StatefulWidget {
  const ReminderFormSheet({
    super.key,
    required this.controller,
    this.reminder,
    this.noteId,
    this.initialTitle = '',
    this.onSaved,
  });

  final TasksController controller;
  final ReminderItem? reminder;

  /// The note that a new reminder is about.
  final String? noteId;
  final String initialTitle;

  /// Called with every saved version, also when the form was closed meanwhile.
  final ValueChanged<ReminderItem>? onSaved;

  @override
  State<ReminderFormSheet> createState() => _ReminderFormSheetState();
}

class _ReminderFormSheetState extends State<ReminderFormSheet> {
  late final TextEditingController _title = TextEditingController(
    text: widget.reminder?.title ?? widget.initialTitle,
  );

  /// Null keeps the time the reminder already has.
  late _TimePreset? _preset = widget.reminder == null ? _TimePreset.in1h : null;
  DateTime? _customTime;
  late final String? _initialRepeat = _repeatChoice(
    widget.reminder?.recurrenceRule,
  );

  /// The rule of the selected repeat chip; null does not repeat.
  late String? _repeat = _initialRepeat;
  String? _titleError;
  String? _error;
  bool _submitting = false;

  static const List<(String?, String)> _repeatOptions = [
    (null, 'none'),
    ('FREQ=DAILY', 'daily'),
    ('FREQ=WEEKLY', 'weekly'),
    ('FREQ=MONTHLY', 'monthly'),
  ];

  /// A plain daily, weekly, or monthly rule selects its chip, whatever day of
  /// the month the server added; any other rule is kept as it is.
  static String? _repeatChoice(String? rule) {
    if (rule == null || rule.isEmpty) {
      return null;
    }
    final repeat = ReminderItem.parseRepeat(rule);
    return repeat != null && repeat.interval == 1
        ? 'FREQ=${repeat.frequency.toUpperCase()}'
        : rule;
  }

  bool get _editing => widget.reminder != null;
  String get _keyPrefix => _editing ? 'edit_reminder' : 'create_reminder';

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _pickCustomTime() async {
    final picked = await pickLocalDateTime(
      context,
      current: _customTime ?? widget.reminder?.nextTime,
      pastRange: const Duration(days: 1),
    );
    if (picked != null && mounted) {
      setState(() {
        _customTime = picked;
        _preset = _TimePreset.custom;
        _error = null;
      });
    }
  }

  DateTime? _resolveTime() {
    final now = DateTime.now();
    return switch (_preset) {
      null => null,
      _TimePreset.in15m => now.toUtc().add(const Duration(minutes: 15)),
      _TimePreset.in1h => now.toUtc().add(const Duration(hours: 1)),
      _TimePreset.tomorrowMorning => DateTime(
        now.year,
        now.month,
        now.day + 1,
        9,
      ).toUtc(),
      _TimePreset.custom => _customTime?.toUtc(),
    };
  }

  Future<void> _submit() async {
    if (_submitting) {
      return;
    }
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _titleError = tr('Write a title', 'Tulis judulnya'));
      return;
    }
    if (_preset == _TimePreset.custom && _customTime == null) {
      setState(() => _error = tr(
          'Choose a date and time',
          'Pilih tanggal dan jam',
        ));
      return;
    }

    final reminder = widget.reminder;
    var remindAt = _resolveTime();
    if (remindAt != null &&
        reminder != null &&
        remindAt.isAtSameMomentAs(reminder.remindAt)) {
      remindAt = null;
    }
    if (remindAt != null && !remindAt.isAfter(DateTime.now().toUtc())) {
      setState(() => _error = tr(
          'Choose a time in the future',
          'Pilih waktu yang akan datang',
        ));
      return;
    }

    Map<String, dynamic>? changes;
    if (reminder != null) {
      changes = <String, dynamic>{
        if (title != reminder.title) 'title': title,
        if (remindAt != null) 'remind_at': remindAt.toIso8601String(),
        if (remindAt != null && reminder.status != 'scheduled')
          'status': 'scheduled',
        if (_repeat != _initialRepeat) 'recurrence_rule': _repeat,
      };
      if (changes.isEmpty) {
        closeSheet(context);
        return;
      }
    }

    _submitting = true;
    setState(() => _error = null);
    final onSaved = widget.onSaved;
    final saved = reminder == null
        ? await widget.controller.createReminder(
            title: title,
            remindAt: remindAt!,
            noteId: widget.noteId,
            recurrenceRule: _repeat,
          )
        : await widget.controller.updateReminder(reminder.id, changes!);
    if (saved != null) {
      onSaved?.call(saved);
    }
    if (!mounted) {
      return;
    }
    if (saved != null) {
      closeSheet(context);
      return;
    }
    setState(() {
      _submitting = false;
      _error =
          widget.controller.errorMessage ??
          (reminder == null
              ? tr('Unable to create reminder', 'Pengingat gagal dibuat')
              : tr('Unable to save reminder', 'Pengingat gagal disimpan'));
    });
  }

  Widget _presetChip(_TimePreset preset, String key, String label) {
    final isSelected = _preset == preset;
    return ChoicePill(
      key: Key('${_keyPrefix}_$key'),
      label: label,
      isSelected: isSelected,
      onTap: _submitting
          ? null
          : () => setState(() {
              // When editing, a second touch returns to the current time.
              _preset = isSelected && _editing ? null : preset;
              _error = null;
            }),
    );
  }

  Widget _repeatChip(String? rule, String key, String label) => ChoicePill(
    key: Key('${_keyPrefix}_repeat_$key'),
    label: label,
    isSelected: _repeat == rule,
    onTap: _submitting ? null : () => setState(() => _repeat = rule),
  );

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final reminder = widget.reminder;
    final initialRepeat = _initialRepeat;

    return TasksSheetBody(
      children: [
        Text(
          _editing
              ? tr('Edit reminder', 'Ubah pengingat')
              : tr('New reminder', 'Pengingat baru'),
          style: textTheme.titleLarge,
        ),
        const SizedBox(height: 14),
        TextField(
          key: Key('${_keyPrefix}_title_field'),
          controller: _title,
          textInputAction: TextInputAction.done,
          inputFormatters: [LengthLimitingTextInputFormatter(255)],
          decoration: InputDecoration(
            labelText: tr('Title', 'Judul'),
            hintText: tr('Call home', 'Telepon rumah'),
            errorText: _titleError,
          ),
          onChanged: (_) {
            if (_titleError != null) {
              setState(() => _titleError = null);
            }
          },
        ),
        SheetSectionLabel(tr('When', 'Kapan')),
        if (reminder != null) ...[
          Text(
            '${tr('Now', 'Sekarang')}: '
            '${formatRelativeDateTime(reminder.nextTime)}',
            style: textTheme.bodyMedium?.copyWith(
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
          if (reminder.isMissed)
            Text(
              '${tr('Due since', 'Berbunyi')} '
              '${formatRelativeDateTime(reminder.remindAt)}',
              style: textTheme.bodyMedium?.copyWith(
                color: tokens.semanticWarning,
              ),
            ),
          const SizedBox(height: 8),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _presetChip(_TimePreset.in15m, 'preset_15m', tr('In 15 min', '15 menit lagi')),
            _presetChip(_TimePreset.in1h, 'preset_1h', tr('In 1 hour', '1 jam lagi')),
            _presetChip(
              _TimePreset.tomorrowMorning,
              'preset_tomorrow',
              tr('Tomorrow 09:00', 'Besok 09.00'),
            ),
            ChoicePill(
              key: Key('${_keyPrefix}_custom_chip'),
              label: _customTime == null
                  ? tr('Choose', 'Pilih waktu')
                  : formatRelativeDateTime(_customTime!),
              isSelected: _preset == _TimePreset.custom,
              onTap: _submitting ? null : _pickCustomTime,
            ),
          ],
        ),
        SheetSectionLabel(tr('Repeat', 'Ulangi')),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (rule, key) in _repeatOptions)
              _repeatChip(
                rule,
                key,
                rule == null ? tr('Once', 'Sekali') : formatRepeat(rule),
              ),
            if (initialRepeat != null &&
                _repeatOptions.every((option) => option.$1 != initialRepeat))
              _repeatChip(
                initialRepeat,
                'custom',
                formatRepeat(initialRepeat),
              ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              _error!,
              style: textTheme.bodySmall?.copyWith(
                color: tokens.semanticDanger,
              ),
            ),
          ),
        ],
        const SizedBox(height: 18),
        MainButton(
          key: Key('${_keyPrefix}_submit_button'),
          label: tr('Save', 'Simpan'),
          isBusy: _submitting,
          onPressed: _submit,
        ),
        if (reminder != null) _buildActions(reminder),
      ],
    );
  }

  Widget _buildActions(ReminderItem reminder) {
    final controller = widget.controller;
    // The sheet closes first, so that the message is not behind it.
    void close({bool isSkipped = false}) {
      final page = Navigator.of(context).context;
      Navigator.of(context).pop();
      closeReminder(page, controller, reminder, isSkipped: isSkipped);
    }

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        alignment: WrapAlignment.spaceEvenly,
        children: [
          if (reminder.status == 'scheduled')
            if (reminder.isRepeating && !reminder.isMissed)
              TextButton(
                key: Key('reminder_skip_${reminder.id}'),
                onPressed: _submitting ? null : () => close(isSkipped: true),
                child: Text(tr('Skip next', 'Lewati sekali')),
              )
            else
              TextButton(
                key: Key('reminder_finish_${reminder.id}'),
                onPressed: _submitting ? null : close,
                child: Text(tr('Mark as done', 'Tandai selesai')),
              ),
          TextButton(
            key: Key('reminder_delete_${reminder.id}'),
            onPressed: _submitting ? null : () => _delete(reminder),
            style: TextButton.styleFrom(
              foregroundColor: context.jarvis.semanticDanger,
            ),
            child: Text(tr('Delete', 'Hapus')),
          ),
        ],
      ),
    );
  }

  Future<void> _delete(ReminderItem reminder) async {
    final isSure = await confirmDelete(
      context,
      kind: tr('reminder', 'pengingat'),
      name: reminder.title,
    );
    if (!isSure || !mounted) {
      return;
    }
    if (await widget.controller.deleteReminder(reminder.id)) {
      if (mounted) {
        closeSheet(context);
      }
    } else if (mounted) {
      setState(() => _error = widget.controller.errorMessage);
    }
  }
}
