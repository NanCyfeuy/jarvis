import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../shared/widgets/app_ui.dart';
import 'tasks_format.dart';

/// Lets the user choose one of [courses] or write a new one. Null when the
/// sheet was closed without a choice. [none] names the choice of no course,
/// which gives an empty text.
Future<String?> pickCourse(
  BuildContext context,
  List<String> courses,
  String? selected, {
  String? none,
}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) =>
      _CourseSheet(courses: courses, selected: selected, none: none),
);

class _CourseSheet extends StatefulWidget {
  const _CourseSheet({
    required this.courses,
    required this.selected,
    required this.none,
  });

  final List<String> courses;
  final String? selected;
  final String? none;

  @override
  State<_CourseSheet> createState() => _CourseSheetState();
}

class _CourseSheetState extends State<_CourseSheet> {
  final TextEditingController _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _useNew() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      return;
    }
    // The same name in other letters is the same course.
    final known = widget.courses.where(
      (course) => course.toLowerCase() == name.toLowerCase(),
    );
    Navigator.of(context).pop(known.firstOrNull ?? name);
  }

  @override
  Widget build(BuildContext context) => TasksSheetBody(
    children: [
      Text(
        tr('Course', 'Mata kuliah'),
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (widget.none case final none?)
            ChoicePill(
              key: const Key('course_none'),
              label: none,
              isSelected: widget.selected == null,
              onTap: () => Navigator.of(context).pop(''),
            ),
          for (final course in widget.courses)
            ChoicePill(
              key: Key('course_$course'),
              label: course,
              isSelected: course == widget.selected,
              onTap: () => Navigator.of(context).pop(course),
            ),
        ],
      ),
      const SizedBox(height: 12),
      TextField(
        key: const Key('course_new'),
        controller: _name,
        autofocus: widget.courses.isEmpty,
        maxLength: 100,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(
          counterText: '',
          labelText: tr('Other course', 'Mata kuliah lain'),
          suffixIcon: IconButton(
            key: const Key('course_use'),
            tooltip: tr('Use', 'Pakai'),
            onPressed: _useNew,
            icon: const Icon(LucideIcons.check),
          ),
        ),
        onSubmitted: (_) => _useNew(),
      ),
    ],
  );
}
