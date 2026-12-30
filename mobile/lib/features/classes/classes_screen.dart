import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/class_item.dart';
import '../../core/models/semester.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'class_form_screen.dart';
import 'classes_controller.dart';
import 'semesters_screen.dart';
import 'timetable.dart';

Future<void> openClasses(BuildContext context, ClassesController controller) =>
    _open(context, ClassesScreen(controller: controller));

/// Opens the form of [item], or an empty one.
Future<void> openClassForm(
  BuildContext context,
  ClassesController controller, {
  ClassItem? item,
  String? semesterId,
}) => _open(
  context,
  ClassFormScreen(controller: controller, item: item, semesterId: semesterId),
);

Future<T?> _open<T>(BuildContext context, Widget screen) {
  // The keyboard would open again when the user comes back.
  FocusManager.instance.primaryFocus?.unfocus();
  return Navigator.of(
    context,
  ).push(MaterialPageRoute<T>(builder: (_) => screen));
}

/// The classes of the week, by day, for one semester at a time.
class ClassesScreen extends StatefulWidget {
  const ClassesScreen({super.key, required this.controller});

  final ClassesController controller;

  @override
  State<ClassesScreen> createState() => _ClassesScreenState();
}

class _ClassesScreenState extends State<ClassesScreen> {
  /// Null until the user chose. [kNoSemester] stands for the classes without.
  String? _chosen;

  ClassesController get controller => widget.controller;

  Semester? get _semester {
    if (_chosen == kNoSemester && controller.classesOf(null).isNotEmpty) {
      return null;
    }
    return controller.semester(_chosen) ??
        controller.presentSemester ??
        (controller.classesOf(null).isEmpty
            ? controller.semesters.firstOrNull
            : null);
  }

  Future<void> _chooseSemester() async {
    final id = await _open<String>(
      context,
      SemestersScreen(controller: controller),
    );
    if (id != null && mounted) {
      setState(() => _chosen = id);
    }
  }

  Future<void> _addSemester() async {
    final id = await _open<String>(
      context,
      SemesterFormScreen(controller: controller),
    );
    if (id != null && mounted) {
      setState(() => _chosen = id);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AddButtonScope(
      page: _semester?.id ?? kNoSemester,
      builder: (context, isShown) => Scaffold(
        appBar: SubPageBar(title: tr('Class schedule', 'Jadwal kuliah')),
        floatingActionButton: AddButton(
          key: const Key('classes_add'),
          isShown: isShown,
          tooltip: tr('New class', 'Kuliah baru'),
          onPressed: () =>
              openClassForm(context, controller, semesterId: _semester?.id),
        ),
        body: SafeArea(
          top: false,
          child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => RefreshIndicator(
              onRefresh: controller.load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.only(top: 8, bottom: 96),
                children: [
                  for (final card in _buildCards(context))
                    PageItem(child: card),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildCards(BuildContext context) {
    final error = controller.errorMessage;
    final today = controller.today;
    final semester = _semester;
    final shown = controller.classesOf(semester?.id);
    final isOver = semester?.isEnded(today) ?? false;
    final current = [
      for (final item in shown)
        if (semester != null || !item.isEnded(today)) item,
    ];
    final ended = [
      for (final item in shown)
        if (semester == null && item.isEnded(today)) item,
    ];
    return [
      if (error != null)
        NoticeCard(
          icon: LucideIcons.circleAlert,
          hue: JarvisHue.red,
          title: tr('Something went wrong', 'Ada yang gagal'),
          subtitle: error,
          action: tr('Try again', 'Coba lagi'),
          actionKey: const Key('classes_retry'),
          onAction: controller.load,
        ),
      if (controller.remindersAreBlocked)
        NoticeCard(
          icon: LucideIcons.bell,
          hue: JarvisHue.orange,
          title: tr('Reminders are off', 'Pengingat mati'),
          subtitle: tr(
            '$assistantName may not show notifications',
            '$assistantName belum boleh menampilkan notifikasi',
          ),
          action: tr('Turn on', 'Nyalakan'),
          onAction: controller.allowReminders,
        ),
      if (controller.semesters.isNotEmpty) _buildSemester(semester, today),
      if (!controller.hasLoaded && controller.classes.isEmpty)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        )
      else if (current.isEmpty && error == null)
        AppCard(
          title: tr('No classes yet', 'Belum ada jadwal kuliah'),
          children: [
            EmptyText(
              tr(
                'Enter the classes of your week once. They then show up by '
                    'themselves on Today, with a reminder if you like.',
                'Isi kuliah mingguan Anda sekali saja. Setelah itu muncul '
                    'sendiri di Hari ini, dengan pengingat bila Anda mau.',
              ),
            ),
            if (controller.semesters.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: MainButton(
                  key: const Key('classes_first_semester'),
                  label: tr('Start with a semester', 'Mulai dari semester'),
                  onPressed: _addSemester,
                ),
              ),
          ],
        ),
      for (var weekday = 1; weekday <= 7; weekday++)
        if (current.any((item) => item.weekday == weekday))
          AppCard(
            key: Key('classes_day_$weekday'),
            isPlain: true,
            title: weekdayName(weekday),
            trailing: weekday == today.weekday && !isOver
                ? Text(
                    tr('Today', 'Hari ini'),
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: context.jarvis.brandAccent,
                    ),
                  )
                : null,
            children: [
              for (final item in current)
                if (item.weekday == weekday)
                  TimetableRow.lesson(
                    item,
                    key: Key('class_${item.id}'),
                    isOver: isOver,
                    onTap: () => openClassForm(context, controller, item: item),
                  ),
            ],
          ),
      if (ended.isNotEmpty)
        AppCard(
          key: const Key('classes_ended'),
          isPlain: true,
          title: tr('Ended', 'Sudah berakhir'),
          children: [
            for (final item in ended)
              TimetableRow.lesson(
                item,
                key: Key('class_${item.id}'),
                isOver: true,
                detail:
                    '${weekdayName(item.weekday)}, '
                    '${tr('until', 'sampai')} '
                    '${formatShortDay(item.until!, now: today)}',
                onTap: () => openClassForm(context, controller, item: item),
              ),
          ],
        ),
    ];
  }

  Widget _buildSemester(Semester? semester, DateTime today) {
    String day(DateTime value) =>
        '${weekdayName(value.weekday)}, ${formatShortDay(value, now: today)}';
    final text = semester == null
        ? null
        : semester.isEnded(today)
        ? tr(
            'Over. Its classes no longer show on Today.',
            'Sudah selesai. Kuliahnya tidak lagi muncul di Hari ini.',
          )
        : semester.isComing(today)
        ? tr(
            'Starts on ${day(semester.start)}. Until then its classes do not '
                'show on Today.',
            'Mulai ${day(semester.start)}. Sebelum itu, kuliahnya belum '
                'muncul di Hari ini.',
          )
        : tr('Until ${day(semester.end)}.', 'Sampai ${day(semester.end)}.');
    return AppCard(
      children: [
        AppRow(
          key: const Key('classes_semester'),
          minHeight: 60,
          leading: IconBubble(
            LucideIcons.calendarRange,
            semester?.isEnded(today) ?? true ? JarvisHue.grey : JarvisHue.blue,
            size: 36,
          ),
          title: semester?.name ?? tr('Without a semester', 'Tanpa semester'),
          subtitleWidget: text == null
              ? null
              : Text(text, style: Theme.of(context).textTheme.bodySmall),
          trailing: const Icon(LucideIcons.chevronsUpDown, size: 20),
          keepsTrailing: true,
          onTap: _chooseSemester,
        ),
      ],
    );
  }
}
