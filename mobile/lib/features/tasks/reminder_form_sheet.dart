import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import 'tasks_controller.dart';
import 'tasks_format.dart';

enum _TimePreset { in15m, in1h, tomorrowMorning, custom }

/// Creates a reminder, or edits [reminder] when one is given.
class ReminderFormSheet extends StatefulWidget {
  const ReminderFormSheet({
    super.key,
    required this.controller,
    this.reminder,
    this.onSaved,
  });

  final TasksController controller;
  final ReminderItem? reminder;

  /// Called with every saved version, also when the form was closed meanwhile.
  final ValueChanged<ReminderItem>? onSaved;

  @override
  State<ReminderFormSheet> createState() => _ReminderFormSheetState();
}

class _ReminderFormSheetState extends State<ReminderFormSheet> {
  late final TextEditingController _title = TextEditingController(
    text: widget.reminder?.title ?? '',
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

  static const List<(String?, String, String)> _repeatOptions = [
    (null, 'none', 'Does not repeat'),
    ('FREQ=DAILY', 'daily', 'Daily'),
    ('FREQ=WEEKLY', 'weekly', 'Weekly'),
    ('FREQ=MONTHLY', 'monthly', 'Monthly'),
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
      setState(() => _titleError = 'Title is required');
      return;
    }
    if (_preset == _TimePreset.custom && _customTime == null) {
      setState(() => _error = 'Please choose a custom date and time');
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
      setState(() => _error = 'Choose a time in the future');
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
              ? 'Unable to create reminder'
              : 'Unable to save reminder');
    });
  }

  Widget _presetChip(_TimePreset preset, String key, String label) {
    return ChoiceChip(
      key: Key('${_keyPrefix}_$key'),
      label: Text(label),
      selected: _preset == preset,
      onSelected: _submitting
          ? null
          : (selected) => setState(() {
              // When editing, deselecting returns to the current time.
              _preset = !selected && _editing ? null : preset;
              _error = null;
            }),
    );
  }

  Widget _repeatChip(String? rule, String key, String label) {
    return ChoiceChip(
      key: Key('${_keyPrefix}_repeat_$key'),
      label: Text(label),
      selected: _repeat == rule,
      onSelected: _submitting
          ? null
          : (_) => setState(() => _repeat = rule),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final reminder = widget.reminder;
    final initialRepeat = _initialRepeat;

    return TasksSheetBody(
      children: [
        Text(
          _editing ? 'Edit Reminder' : 'New Reminder',
          style: textTheme.titleMedium,
        ),
        const SizedBox(height: 14),
        TextField(
          key: Key('${_keyPrefix}_title_field'),
          controller: _title,
          textInputAction: TextInputAction.done,
          inputFormatters: [LengthLimitingTextInputFormatter(255)],
          decoration: InputDecoration(
            labelText: 'Title',
            hintText: 'What should JARVIS remind you about?',
            errorText: _titleError,
          ),
          onChanged: (_) {
            if (_titleError != null) {
              setState(() => _titleError = null);
            }
          },
        ),
        const SheetSectionLabel('Remind At'),
        if (reminder != null) ...[
          Text(
            'Current: ${formatLocalDateTime(reminder.nextTime)}',
            style: textTheme.bodyMedium?.copyWith(
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
          if (reminder.isMissed)
            Text(
              'Due since ${formatRelativeDateTime(reminder.remindAt)}',
              style: textTheme.bodyMedium?.copyWith(
                color: tokens.semanticWarning,
              ),
            ),
          const SizedBox(height: 8),
        ],
        Wrap(
          spacing: 8,
          children: [
            _presetChip(_TimePreset.in15m, 'preset_15m', 'In 15m'),
            _presetChip(_TimePreset.in1h, 'preset_1h', 'In 1h'),
            _presetChip(
              _TimePreset.tomorrowMorning,
              'preset_tomorrow',
              'Tomorrow 09:00',
            ),
            ChoiceChip(
              key: Key('${_keyPrefix}_custom_chip'),
              label: Text(
                _customTime == null
                    ? 'Custom'
                    : 'Custom · ${formatLocalDateTime(_customTime!)}',
              ),
              selected: _preset == _TimePreset.custom,
              onSelected: _submitting ? null : (_) => _pickCustomTime(),
            ),
          ],
        ),
        const SheetSectionLabel('Repeat'),
        Wrap(
          spacing: 8,
          children: [
            for (final (rule, key, label) in _repeatOptions)
              _repeatChip(rule, key, label),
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
        FilledButton(
          key: Key('${_keyPrefix}_submit_button'),
          onPressed: _submitting ? null : _submit,
          child: Text(
            _editing
                ? (_submitting ? 'Saving...' : 'Save')
                : (_submitting ? 'Scheduling...' : 'Create Reminder'),
          ),
        ),
      ],
    );
  }
}
