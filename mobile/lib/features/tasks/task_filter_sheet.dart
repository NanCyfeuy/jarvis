import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../shared/widgets/app_ui.dart';
import 'task_filters.dart';
import 'task_labels.dart';
import 'tasks_controller.dart';
import 'tasks_format.dart';

String taskSortLabel(TaskSort sort) => switch (sort) {
  TaskSort.due => tr('Nearest deadline', 'Tenggat terdekat'),
  TaskSort.given => tr('Newest given', 'Baru diberikan'),
  TaskSort.course => tr('Course', 'Mata kuliah'),
};

String givenRangeLabel(TaskFilters filters) {
  final from = filters.from;
  final to = filters.to;
  return switch (filters.given) {
    GivenRange.any => tr('Any time', 'Kapan saja'),
    GivenRange.last30Days => tr('Last 30 days', '30 hari terakhir'),
    GivenRange.semester => tr('This semester', 'Semester ini'),
    GivenRange.custom when from != null && to != null =>
      from == to
          ? formatShortDay(from)
          : '${formatShortDay(from)} – ${formatShortDay(to)}',
    GivenRange.custom => tr('Choose dates', 'Pilih tanggal'),
  };
}

/// Chooses which tasks the list shows, and in which order.
class TaskFilterSheet extends StatefulWidget {
  const TaskFilterSheet({super.key, required this.controller});

  final TasksController controller;

  @override
  State<TaskFilterSheet> createState() => _TaskFilterSheetState();
}

class _TaskFilterSheetState extends State<TaskFilterSheet> {
  late TaskFilters _filters = widget.controller.filters;

  void _set(TaskFilters filters) => setState(() => _filters = filters);

  Set<String> _toggled(Set<String> names, String name) =>
      names.contains(name) ? names.difference({name}) : {...names, name};

  Future<void> _pickGiven() async {
    final now = DateTime.now();
    final from = _filters.from;
    final to = _filters.to;
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 10),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDateRange: from == null || to == null
          ? null
          : DateTimeRange(start: from, end: to),
    );
    if (picked != null && mounted) {
      _set(
        _filters.withGiven(
          GivenRange.custom,
          from: picked.start,
          to: picked.end,
        ),
      );
    }
  }

  void _apply() {
    widget.controller.setFilters(_filters);
    Navigator.of(context).pop();
  }

  Widget _buildPills(List<Widget> pills) =>
      Wrap(spacing: 8, runSpacing: 8, children: pills);

  @override
  Widget build(BuildContext context) {
    // A chosen course stays in reach when no task uses it any more.
    final courses = {...widget.controller.courses, ..._filters.courses};
    return TasksSheetBody(
      footer: Padding(
        padding: const EdgeInsets.only(top: 16),
        child: MainButton(
          key: const Key('filter_apply'),
          label: tr('Apply', 'Terapkan'),
          onPressed: _apply,
        ),
      ),
      children: [
        // Very large text moves the button to its own line.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              tr('Filter tasks', 'Filter tugas'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            TextButton(
              key: const Key('filter_reset'),
              onPressed: () => _set(const TaskFilters()),
              child: Text(tr('Reset', 'Atur ulang')),
            ),
          ],
        ),
        SheetSectionLabel(tr('Status', 'Status')),
        _buildPills([
          for (final status in taskStatuses)
            ChoicePill(
              key: Key('filter_status_$status'),
              label: taskStatusLabel(status),
              isSelected: _filters.statuses.contains(status),
              onTap: () => _set(
                _filters.copyWith(statuses: _toggled(_filters.statuses, status)),
              ),
            ),
        ]),
        if (courses.isNotEmpty) ...[
          SheetSectionLabel(tr('Course', 'Mata kuliah')),
          _buildPills([
            for (final course in courses)
              ChoicePill(
                key: Key('filter_course_$course'),
                label: course,
                isSelected: _filters.courses.contains(course),
                onTap: () => _set(
                  _filters.copyWith(courses: _toggled(_filters.courses, course)),
                ),
              ),
          ]),
        ],
        SheetSectionLabel(tr('Date given', 'Tanggal diberikan')),
        _buildPills([
          for (final range in GivenRange.values)
            ChoicePill(
              key: Key('filter_given_${range.name}'),
              label: givenRangeLabel(
                range == _filters.given
                    ? _filters
                    : const TaskFilters().withGiven(range),
              ),
              isSelected: range == _filters.given,
              onTap: range == GivenRange.custom
                  ? _pickGiven
                  : () => _set(_filters.withGiven(range)),
            ),
        ]),
        SheetSectionLabel(tr('Sort by', 'Urutkan')),
        _buildPills([
          for (final sort in TaskSort.values)
            ChoicePill(
              key: Key('filter_sort_${sort.name}'),
              label: taskSortLabel(sort),
              isSelected: sort == _filters.sort,
              onTap: () => _set(_filters.copyWith(sort: sort)),
            ),
        ]),
      ],
    );
  }
}
