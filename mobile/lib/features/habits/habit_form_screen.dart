import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/habit_item.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'habit_labels.dart';
import 'habits_controller.dart';

/// Adds a habit, or changes [habit].
class HabitFormScreen extends StatefulWidget {
  const HabitFormScreen({super.key, required this.controller, this.habit});

  final HabitsController controller;
  final HabitItem? habit;

  @override
  State<HabitFormScreen> createState() => _HabitFormScreenState();
}

class _HabitFormScreenState extends State<HabitFormScreen> {
  static const _firstRemindTime = TimeOfDay(hour: 7, minute: 0);

  late final TextEditingController _name = TextEditingController(
    text: widget.habit?.name,
  );
  late String _icon = widget.habit?.icon ?? habitIcons.keys.first;
  late final Set<int> _weekdays = {
    ...widget.habit?.weekdays ?? const [1, 2, 3, 4, 5, 6, 7],
  };
  late TimeOfDay? _remindTime = _parse(widget.habit?.remindTime);
  late bool _sharesWithAi = widget.habit?.sharesWithAi ?? false;
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  static TimeOfDay? _parse(String? text) {
    final parts = text?.split(':').map(int.tryParse).toList();
    return parts == null || parts.length != 2 || parts.contains(null)
        ? null
        : TimeOfDay(hour: parts[0]!, minute: parts[1]!);
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _remindTime ?? _firstRemindTime,
    );
    if (picked != null && mounted) {
      setState(() => _remindTime = picked);
    }
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty || _weekdays.isEmpty) {
      setState(
        () => _problem = name.isEmpty
            ? tr('Give the habit a name.', 'Isi nama kebiasaannya.')
            : tr('Choose at least one day.', 'Pilih minimal satu hari.'),
      );
      return;
    }
    final time = _remindTime;
    String two(int number) => '$number'.padLeft(2, '0');
    final saved = await widget.controller.save({
      'name': name,
      'icon': _icon,
      'weekdays': _weekdays.toList()..sort(),
      'remind_time': time == null
          ? null
          : '${two(time.hour)}:${two(time.minute)}',
      'share_with_ai': _sharesWithAi,
    }, id: widget.habit?.id);
    _finish(saved);
  }

  void _finish(bool succeeded) {
    if (!mounted) {
      return;
    }
    if (succeeded) {
      Navigator.of(context).pop();
    } else {
      setState(() => _problem = widget.controller.errorMessage);
    }
  }

  Future<void> _remove(HabitItem habit) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Delete this habit?', 'Hapus kebiasaan ini?')),
        content: Text(
          tr(
            'All marks of “${habit.name}” are deleted too.',
            'Semua tanda “${habit.name}” ikut terhapus.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Cancel', 'Batal')),
          ),
          TextButton(
            key: const Key('habit_delete_confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: context.jarvis.semanticDanger,
            ),
            child: Text(tr('Delete', 'Hapus')),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    final isRemoved = await widget.controller.remove(habit.id);
    if (!mounted) {
      return;
    }
    if (isRemoved) {
      // The page of the habit has nothing left to show.
      Navigator.of(context)
        ..pop()
        ..pop();
    } else {
      setState(() => _problem = widget.controller.errorMessage);
    }
  }

  @override
  Widget build(BuildContext context) {
    final habit = widget.habit;
    final textTheme = Theme.of(context).textTheme;
    final tokens = context.jarvis;
    final time = _remindTime;
    final problem = _problem;
    return SubPage(
      title: habit == null
          ? tr('New habit', 'Kebiasaan baru')
          : tr('Edit habit', 'Ubah kebiasaan'),
      actions: [
        if (habit != null)
          IconButton(
            key: const Key('habit_delete'),
            tooltip: tr('Delete', 'Hapus'),
            onPressed: () => _remove(habit),
            icon: const Icon(LucideIcons.trash2, size: 22),
          ),
        const SizedBox(width: 4),
      ],
      button: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) => MainButton(
          key: const Key('habit_save'),
          label: tr('Save', 'Simpan'),
          isBusy: widget.controller.isSaving,
          onPressed: _save,
        ),
      ),
      children: [
        AppCard(
          title: tr('Name', 'Nama'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                key: const Key('habit_name'),
                controller: _name,
                autofocus: habit == null,
                maxLength: 100,
                textCapitalization: TextCapitalization.sentences,
                style: textTheme.bodyLarge?.copyWith(fontSize: 18),
                decoration: InputDecoration(
                  hintText: tr('Read 20 minutes', 'Baca 20 menit'),
                  filled: false,
                  counterText: '',
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                ),
              ),
            ),
          ],
        ),
        AppCard(
          title: tr('Icon', 'Ikon'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              child: GridView.count(
                crossAxisCount: 6,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  for (final MapEntry(:key, :value) in habitIcons.entries)
                    Semantics(
                      label: tr(value.en, value.id),
                      button: true,
                      selected: key == _icon,
                      child: InkResponse(
                        key: Key('habit_icon_$key'),
                        onTap: () => setState(() => _icon = key),
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                width: 2,
                                color: key == _icon
                                    ? tokens.brandAccent
                                    : Colors.transparent,
                              ),
                            ),
                            child: IconBubble(value.icon, value.hue, size: 38),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        AppCard(
          title: tr('Days', 'Hari'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Row(
                children: [
                  for (var weekday = 1; weekday <= 7; weekday++)
                    Expanded(child: _buildDay(context, weekday)),
                ],
              ),
            ),
          ],
        ),
        AppCard(
          children: [
            AppRow(
              key: const Key('habit_remind_time'),
              minHeight: 64,
              leading: const Icon(LucideIcons.bell, size: 22),
              title: tr('Reminder', 'Pengingat'),
              subtitle: time == null
                  ? tr('Off', 'Mati')
                  : tr('At ', 'Pukul ') + formatClock(time.hour, time.minute),
              onTap: _pickTime,
              keepsTrailing: true,
              trailing: Switch(
                key: const Key('habit_remind_switch'),
                value: time != null,
                onChanged: (isOn) => isOn
                    ? _pickTime()
                    : setState(() => _remindTime = null),
              ),
            ),
            AppRow(
              minHeight: 64,
              leading: const Icon(LucideIcons.lock, size: 22),
              title: tr('Used in JARVIS chat', 'Dipakai di chat JARVIS'),
              subtitle: _sharesWithAi
                  ? tr(
                      'On: JARVIS can see and mark it',
                      'Nyala: JARVIS bisa melihat dan menandainya',
                    )
                  : tr(
                      'Off: it is not sent to the AI',
                      'Mati: datanya tidak dikirim ke AI',
                    ),
              onTap: () => setState(() => _sharesWithAi = !_sharesWithAi),
              keepsTrailing: true,
              trailing: Switch(
                key: const Key('habit_share_switch'),
                value: _sharesWithAi,
                onChanged: (isOn) => setState(() => _sharesWithAi = isOn),
              ),
            ),
          ],
        ),
        if (problem != null)
          Text(
            problem,
            key: const Key('habit_problem'),
            style: textTheme.bodyMedium?.copyWith(color: tokens.semanticDanger),
          ),
      ],
    );
  }

  Widget _buildDay(BuildContext context, int weekday) {
    final tokens = context.jarvis;
    final isOn = _weekdays.contains(weekday);
    return Semantics(
      label: weekdayName(weekday),
      button: true,
      selected: isOn,
      excludeSemantics: true,
      child: InkResponse(
        key: Key('habit_weekday_$weekday'),
        radius: 24,
        onTap: () => setState(
          () => isOn ? _weekdays.remove(weekday) : _weekdays.add(weekday),
        ),
        child: SizedBox(
          height: 48,
          child: Center(
            child: Container(
              width: 42,
              height: 42,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isOn ? tokens.brandAccent : null,
                border: isOn ? null : Border.all(color: tokens.borderStrong),
              ),
              child: Text(
                weekdayShort(weekday),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: isOn ? tokens.brandOnAccent : tokens.textPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
