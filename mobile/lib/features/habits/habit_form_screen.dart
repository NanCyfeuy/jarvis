import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/habit_item.dart';
import '../../core/theme.dart';
import '../../shared/symbols.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/symbol_picker.dart';
import '../../shared/widgets/weekday_picker.dart';
import 'habit_labels.dart';
import 'habits_controller.dart';
import 'own_hue_sheet.dart';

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
  late String _icon =
      widget.habit?.icon ?? SymbolKind.habit.suggestions.first;
  late String? _color = widget.habit?.color;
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
      'color': _color,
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

  /// A colour to choose; null keeps that of the symbol.
  Widget _hueButton(BuildContext context, AppHue? hue) {
    final name = hue is Enum ? (hue as Enum).name : null;
    final isSelected = name == null
        ? habitColorOf(_color) == null
        : _color == name;
    return _colorButton(
      context,
      key: Key('habit_color_${name ?? 'auto'}'),
      label: hue == null
          ? tr('Color of the icon', 'Warna ikon')
          : hueName(hue),
      isSelected: isSelected,
      icon: hue == null ? LucideIcons.circleDashed : LucideIcons.circle,
      hue: hue ?? habitIconOf(_icon).hue,
      onPressed: () => setState(() => _color = name),
    );
  }

  /// Opens the sheet that mixes a colour.
  Widget _ownButton(BuildContext context) {
    final own = CustomHue.tryParse(_color);
    return _colorButton(
      context,
      key: const Key('habit_color_own'),
      label: tr('Your own', 'Pilih sendiri'),
      isSelected: own != null,
      icon: LucideIcons.palette,
      hue: own,
      onPressed: () async {
        final mixed = await showOwnHueSheet(
          context,
          initial: own,
          icon: habitIconOf(_icon).icon,
        );
        if (mixed != null && mounted) {
          setState(() => _color = mixed.stored);
        }
      },
    );
  }

  /// The chosen one has a tick, so that colour alone does not tell it.
  Widget _colorButton(
    BuildContext context, {
    required Key key,
    required String label,
    required bool isSelected,
    required IconData icon,
    required AppHue? hue,
    required VoidCallback onPressed,
  }) => IconButton(
    key: key,
    tooltip: label,
    isSelected: isSelected,
    onPressed: onPressed,
    style: IconButton.styleFrom(
      minimumSize: const Size.square(JarvisSpacing.minTouchTarget),
      backgroundColor: isSelected ? context.jarvis.bgSurfaceRaised : null,
    ),
    icon: Icon(
      isSelected ? LucideIcons.circleCheck : icon,
      size: 24,
      color: hue?.foreground(context) ?? context.jarvis.textSecondary,
    ),
  );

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
            CardField(
              key: const Key('habit_name'),
              controller: _name,
              autofocus: habit == null,
              maxLength: 100,
              fontSize: 18,
              hint: tr('Read 20 minutes', 'Baca 20 menit'),
            ),
          ],
        ),
        AppCard(
          title: tr('Icon', 'Ikon'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              child: SymbolField(
                keyPrefix: 'habit_icon_',
                kind: SymbolKind.habit,
                selected: _icon,
                color: (habitColorOf(_color) ?? habitIconOf(_icon).hue)
                        .foreground(context),
                onSelected: (icon) => setState(() => _icon = icon),
              ),
            ),
          ],
        ),
        AppCard(
          title: tr('Color', 'Warna'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              child: Wrap(
                children: [
                  for (final hue in <AppHue?>[
                    null,
                    ...JarvisHue.values,
                    ...ExtraHue.values,
                  ])
                    _hueButton(context, hue),
                  _ownButton(context),
                ],
              ),
            ),
          ],
        ),
        AppCard(
          title: tr('Days', 'Hari'),
          children: [
            WeekdayPicker(
              keyPrefix: 'habit_weekday',
              selected: _weekdays,
              onTap: (weekday) => setState(
                () => _weekdays.remove(weekday) || _weekdays.add(weekday),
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
                onChanged: (isOn) =>
                    isOn ? _pickTime() : setState(() => _remindTime = null),
              ),
            ),
            AppRow(
              minHeight: 64,
              leading: const Icon(LucideIcons.lock, size: 22),
              title: tr('Used in $assistantName chat', 'Dipakai di chat $assistantName'),
              subtitle: _sharesWithAi
                  ? tr(
                      'On: $assistantName can see and mark it',
                      'Nyala: $assistantName bisa melihat dan menandainya',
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
}
