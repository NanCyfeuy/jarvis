import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/achievements.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/option_sheet.dart';
import '../tasks/course_sheet.dart';
import 'achievement_labels.dart';
import 'achievements_controller.dart';

/// Adds a goal of the user, or changes [goal].
class GoalFormScreen extends StatefulWidget {
  const GoalFormScreen({
    super.key,
    required this.controller,
    this.courses = const [],
    this.goal,
  });

  final AchievementsController controller;
  final List<String> courses;
  final OwnGoal? goal;

  @override
  State<GoalFormScreen> createState() => _GoalFormScreenState();
}

class _GoalFormScreenState extends State<GoalFormScreen> {
  late final TextEditingController _name = TextEditingController(
    text: widget.goal?.name,
  );
  late final TextEditingController _target = TextEditingController(
    text: widget.goal?.target.toString(),
  );
  late GoalKind _kind = widget.goal?.kind ?? GoalKind.tasks;
  late String? _category = widget.goal?.category;
  late String? _habitId = widget.goal?.habitId;
  // Null counts from the beginning.
  late DateTime? _start = widget.goal == null
      ? dayOf(DateTime.now())
      : widget.goal!.startDate;
  late DateTime? _deadline = widget.goal?.deadline;
  Map<String, String> _habits = const {};
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(
      widget.controller.habitChoices().then((habits) {
        if (mounted) {
          setState(() => _habits = habits);
        }
      }),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _target.dispose();
    super.dispose();
  }

  static String _isoDay(DateTime day) =>
      '${day.year}-${'${day.month}'.padLeft(2, '0')}-'
      '${'${day.day}'.padLeft(2, '0')}';

  String? get _habitName =>
      _habits[_habitId] ??
      (_habitId == widget.goal?.habitId ? widget.goal?.habitName : null);

  Future<void> _pickKind() async {
    final picked = await pickOption(context, {
      for (final kind in GoalKind.values) kind: goalKindName(kind),
    }, _kind);
    if (picked != null && mounted) {
      setState(() => _kind = picked);
    }
  }

  Future<void> _pickHabit() async {
    if (_habits.isEmpty) {
      setState(
        () => _problem = tr(
          'There is no habit yet.',
          'Belum ada kebiasaan.',
        ),
      );
      return;
    }
    final picked = await pickOption(context, _habits, _habitId ?? '');
    if (picked != null && mounted) {
      setState(() => _habitId = picked);
    }
  }

  Future<void> _pickCategory() async {
    final picked = await pickCourse(
      context,
      widget.courses,
      _category,
      none: tr('All categories', 'Semua kategori'),
    );
    if (picked != null && mounted) {
      setState(() => _category = picked.isEmpty ? null : picked);
    }
  }

  Future<DateTime?> _pickDay(DateTime? day) => showDatePicker(
    context: context,
    initialDate: day ?? dayOf(DateTime.now()),
    firstDate: DateTime(2000),
    lastDate: DateTime(2100),
  );

  Future<void> _pickStart() async {
    final choice = await pickOption(context, {
      'day': tr('From a date', 'Sejak suatu tanggal'),
      'beginning': tr('From the beginning', 'Sejak awal'),
    }, _start == null ? 'beginning' : 'day');
    if (choice == null || !mounted) {
      return;
    }
    if (choice == 'beginning') {
      setState(() => _start = null);
      return;
    }
    final picked = await _pickDay(_start);
    if (picked != null && mounted) {
      setState(() => _start = picked);
    }
  }

  Future<void> _pickDeadline() async {
    final picked = await _pickDay(_deadline);
    if (picked != null && mounted) {
      setState(() => _deadline = picked);
    }
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final target = int.tryParse(_target.text.trim()) ?? 0;
    final problem = name.isEmpty
        ? tr('Give the goal a name.', 'Isi nama targetnya.')
        : target < 1 || target > 9999
        ? tr('Give a number from 1 to 9999.', 'Isi angka 1 sampai 9999.')
        : _kind.ofHabit && _habitId == null
        ? tr('Choose the habit.', 'Pilih kebiasaannya.')
        : null;
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    final start = _start;
    final deadline = _deadline;
    final saved = await widget.controller.saveGoal({
      'name': name,
      'kind': _kind.code,
      'target': target,
      'category': _kind.hasCategory ? _category : null,
      'habit_id': _kind.ofHabit ? _habitId : null,
      'from_beginning': start == null,
      if (start != null) 'start_date': _isoDay(start),
      'deadline': deadline == null ? null : _isoDay(deadline),
    }, id: widget.goal?.id);
    _finish(saved);
  }

  void _finish(bool succeeded) {
    if (!mounted) {
      return;
    }
    if (succeeded) {
      Navigator.of(context).pop();
    } else {
      setState(() => _problem = widget.controller.goalError);
    }
  }

  Future<void> _remove(OwnGoal goal) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Delete this goal?', 'Hapus target ini?')),
        content: Text(goal.name),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Cancel', 'Batal')),
          ),
          TextButton(
            key: const Key('goal_delete_confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: context.jarvis.semanticDanger,
            ),
            child: Text(tr('Delete', 'Hapus')),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      _finish(await widget.controller.removeGoal(goal.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final goal = widget.goal;
    final problem = _problem;
    final start = _start;
    final deadline = _deadline;
    return SubPage(
      title: goal == null
          ? tr('New goal', 'Target baru')
          : tr('Edit goal', 'Ubah target'),
      actions: [
        if (goal != null)
          IconButton(
            key: const Key('goal_delete'),
            tooltip: tr('Delete', 'Hapus'),
            onPressed: () => _remove(goal),
            icon: const Icon(LucideIcons.trash2, size: 22),
          ),
        const SizedBox(width: 4),
      ],
      button: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) => MainButton(
          key: const Key('goal_save'),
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
              key: const Key('goal_name'),
              controller: _name,
              autofocus: goal == null,
              maxLength: 60,
              fontSize: 18,
              hint: tr('Read on 30 days', 'Membaca 30 hari'),
            ),
          ],
        ),
        AppCard(
          children: [
            AppRow(
              key: const Key('goal_kind'),
              minHeight: 64,
              leading: Icon(goalLook(_kind).icon, size: 22),
              title: tr('What is counted', 'Yang dihitung'),
              subtitle: goalKindName(_kind),
              onTap: _pickKind,
            ),
            if (_kind.ofHabit)
              AppRow(
                key: const Key('goal_habit'),
                minHeight: 64,
                leading: const Icon(LucideIcons.repeat, size: 22),
                title: tr('Habit', 'Kebiasaan'),
                subtitle: _habitName ?? tr('Choose one', 'Pilih satu'),
                onTap: _pickHabit,
              ),
            if (_kind.hasCategory)
              AppRow(
                key: const Key('goal_category'),
                minHeight: 64,
                leading: const Icon(LucideIcons.tag, size: 22),
                title: tr('Category', 'Kategori'),
                subtitle:
                    _category ?? tr('All categories', 'Semua kategori'),
                onTap: _pickCategory,
              ),
          ],
        ),
        AppCard(
          title: tr('Number to reach', 'Angka yang dituju'),
          children: [
            CardField(
              key: const Key('goal_target'),
              controller: _target,
              maxLength: 4,
              fontSize: 18,
              keyboardType: TextInputType.number,
              hint: '30',
            ),
          ],
        ),
        AppCard(
          children: [
            AppRow(
              key: const Key('goal_start'),
              minHeight: 64,
              leading: const Icon(LucideIcons.calendarDays, size: 22),
              title: tr('Counted from', 'Dihitung sejak'),
              subtitle: start == null
                  ? tr('The beginning', 'Awal')
                  : formatDay(start),
              onTap: _pickStart,
            ),
            AppRow(
              key: const Key('goal_deadline'),
              minHeight: 64,
              leading: const Icon(LucideIcons.flag, size: 22),
              title: tr('Deadline', 'Tenggat'),
              subtitle: deadline == null
                  ? tr('None', 'Tidak ada')
                  : formatDay(deadline),
              onTap: _pickDeadline,
              keepsTrailing: true,
              trailing: Switch(
                key: const Key('goal_deadline_switch'),
                value: deadline != null,
                onChanged: (isOn) =>
                    isOn ? _pickDeadline() : setState(() => _deadline = null),
              ),
            ),
          ],
        ),
        if (problem != null)
          Text(
            problem,
            key: const Key('goal_problem'),
            style: TextStyle(color: context.jarvis.semanticDanger),
          ),
      ],
    );
  }
}
