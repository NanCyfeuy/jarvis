import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/device/phone_calendar.dart';
import '../../core/l10n.dart';
import '../../core/models/class_item.dart';
import '../../core/models/domain_models.dart';
import '../../core/models/event_item.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/failure_card.dart';
import '../../shared/widgets/list_page.dart';
import '../../shared/widgets/month_grid.dart';
import '../classes/class_labels.dart';
import '../classes/classes_controller.dart';
import '../classes/classes_screen.dart';
import '../classes/timetable.dart';
import '../events/event_form_screen.dart';
import '../events/events_controller.dart';
import '../tasks/task_labels.dart';
import '../tasks/tasks_controller.dart';
import 'calendar_event_sheet.dart';
import 'calendar_labels.dart';
import 'calendar_week_controller.dart';
import 'phone_calendar_sync.dart';
import 'phone_event.dart';

const _overlapLineLimit = 3;

class CalendarWeekScreen extends StatefulWidget {
  const CalendarWeekScreen({
    super.key,
    required this.apiClient,
    this.classesController,
    this.eventsController,
    this.tasksController,
    this.phoneSync,
    this.onOpenTask,
    this.span = CalendarSpan.month,
    this.day,
    this.now,
    this.openUrl = openInExternalApp,
  });

  final JarvisApiClient apiClient;

  /// Without it, only the events are shown.
  final ClassesController? classesController;

  /// Without it, nothing can be added.
  final EventsController? eventsController;

  /// Without it, the events of the calendar of this phone are not shown.
  final PhoneCalendarSync? phoneSync;

  /// Without it, no deadlines are shown.
  final TasksController? tasksController;
  final ValueChanged<TaskItem>? onOpenTask;

  /// What is shown first.
  final CalendarSpan span;

  /// The day of the month that is shown first. Today without it.
  final DateTime? day;
  final DateTime Function()? now;
  final OpenExternalUrl openUrl;

  @override
  State<CalendarWeekScreen> createState() => _CalendarWeekScreenState();
}

class _CalendarWeekScreenState extends State<CalendarWeekScreen> {
  late final CalendarWeekController _controller;
  late final Timer _minutes;

  DateTime get _now => (widget.now ?? DateTime.now)().toLocal();

  List<ClassItem> get _classes =>
      widget.classesController?.classes ?? const <ClassItem>[];

  /// The open tasks that are due on [day], the earliest first.
  List<TaskItem> _due(DateTime day) => [
    for (final task in widget.tasksController?.tasks ?? const <TaskItem>[])
      if (isOpen(task))
        if (task.dueAt?.toLocal() case final due?
            when DateUtils.isSameDay(due, day))
          task,
  ]..sort((a, b) => a.dueAt!.compareTo(b.dueAt!));

  Future<void> _refresh() => Future.wait<void>([
    ?widget.phoneSync?.run(),
    _controller.load(),
    ?widget.tasksController?.load(),
    ?widget.classesController?.load(),
  ]);

  @override
  void initState() {
    super.initState();
    // Before the first load, which waits for it.
    widget.phoneSync?.run().ignore();
    widget.phoneSync?.addListener(_reload);
    _controller = CalendarWeekController(
      phoneEvents: widget.phoneSync?.itemsBetween,
      apiClient: widget.apiClient,
      now: widget.now,
      span: widget.span,
      day: widget.day,
    )..load();
    // Moves the line of the present time, and asks for what changed elsewhere.
    _minutes = Timer.periodic(const Duration(minutes: 1), (_) {
      setState(() {});
      final state = WidgetsBinding.instance.lifecycleState;
      if (state == null || state == AppLifecycleState.resumed) {
        widget.phoneSync?.run().ignore();
      }
    });
  }

  void _reload() => _controller.load();

  Future<void> _openPhone(PhoneEventItem event) async {
    final phone = widget.phoneSync!.phone;
    PhoneRow? row;
    try {
      row = (await phone.events([event.instance.row])).firstOrNull;
    } catch (_) {
      // The sheet shows what is known of it.
    }
    if (!mounted) {
      return;
    }
    final item = row == null ? null : phoneItem(row, event.instance);
    if (item == null) {
      await showCalendarEventSheet(
        context,
        event,
        openUrl: widget.openUrl,
        onOpen: () => phone.open(
          event.instance.row,
          event.instance.beginMs,
          event.instance.finishMs,
        ),
      );
      return;
    }
    final form = PhoneEventsController(
      apiClient: widget.apiClient,
      phone: phone,
      row: row!,
      instance: event.instance,
      item: item,
    );
    final isChanged = await openEventForm(context, form, item: item);
    // After the page is gone, which still listens while it slides out.
    Future<void>.delayed(const Duration(seconds: 1), form.dispose).ignore();
    if (isChanged && mounted) {
      await widget.phoneSync!.run();
      await _controller.load();
    }
  }

  @override
  void dispose() {
    widget.phoneSync?.removeListener(_reload);
    _minutes.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _openEvent(EventsController events, {EventItem? item}) async {
    final day = _isMonth ? _controller.selectedDay : _controller.today;
    if (await openEventForm(context, events, item: item, day: day) && mounted) {
      await _controller.load();
    }
  }

  Future<void> _add(EventsController events) async {
    final classes = widget.classesController;
    final kind = classes == null
        ? _NewEntry.event
        : await showModalBottomSheet<_NewEntry>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            showDragHandle: true,
            builder: (context) => const _NewEntrySheet(),
          );
    if (!mounted || kind == null) {
      return;
    }
    if (kind == _NewEntry.event) {
      await _openEvent(events);
    } else {
      await openClassForm(
        context,
        classes!,
        semesterId: classes.presentSemester?.id,
      );
    }
  }

  @override
  Widget build(BuildContext context) =>
      AddButtonScope(page: _controller, builder: _buildPage);

  Widget _buildPage(BuildContext context, ValueListenable<bool> isShown) =>
      Scaffold(
        floatingActionButton: switch (widget.eventsController) {
          null => null,
          final events => AddButton(
            key: const Key('calendar_add'),
            isShown: isShown,
            tooltip: tr('Add', 'Tambah'),
            onPressed: () => _add(events),
          ),
        },
        appBar: SubPageBar(
          title: tr('Calendar', 'Kalender'),
          actions: [
            ListenableBuilder(
              listenable: _controller,
              builder: (context, _) => _controller.isCurrentWeek
                  ? const SizedBox.shrink()
                  : TextButton(
                      key: const Key('calendar_week_today'),
                      onPressed: _controller.currentWeek,
                      child: Text(tr('Today', 'Hari ini')),
                    ),
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: SafeArea(
          top: false,
          child: ListenableBuilder(
            listenable: Listenable.merge([
              _controller,
              widget.classesController,
              widget.tasksController,
            ]),
            builder: (context, _) => RefreshIndicator(
              color: context.jarvis.brandAccent,
              onRefresh: _refresh,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.only(
                  top: 4,
                  bottom: widget.eventsController == null ? 20 : 96,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: SegmentBar(
                        segments: [
                          (
                            key: const Key('calendar_span_month'),
                            label: tr('Month', 'Bulan'),
                          ),
                          (
                            key: const Key('calendar_span_week'),
                            label: tr('7 days', '7 hari'),
                          ),
                        ],
                        selected: _controller.span.index,
                        onSelect: (index) =>
                            _controller.show(CalendarSpan.values[index]),
                      ),
                    ),
                    _header(),
                    if (_isMonth) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                        child: MonthGrid(
                          month: _controller.weekStart,
                          cellOf: _cell,
                        ),
                      ),
                      ..._content(context),
                    ],
                    if (widget.classesController case final classes?)
                      _classesRow(context, classes),
                    if (!_isMonth) ...[
                      const SizedBox(height: 12),
                      ..._content(context),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  bool get _isMonth => _controller.span == CalendarSpan.month;

  Iterable<CalendarEventItem> _eventsOn(DateTime day) =>
      (_controller.events?.items ?? const <CalendarEventItem>[]).where(
        (event) => event.isOn(day),
      );

  Widget _cell(DateTime day) => _MonthCell(
    key: Key('calendar_cell_${dayKey(day)}'),
    day: day,
    marks: [
      for (final (:event, :lesson) in scheduleOf(day, _eventsOn(day), _classes))
        if (lesson != null)
          courseHue(lesson.course).foreground(context)
        else if (event != null)
          context.jarvis.brandAccent,
      for (final _ in _due(day)) context.jarvis.semanticWarning,
    ],
    isSelected: day == _controller.selectedDay,
    isToday: day == _controller.today,
    onTap: () => _controller.selectDay(day),
  );

  Widget _header() {
    if (_isMonth) {
      final month = _controller.weekStart;
      return PeriodBar(
        label: MaterialLocalizations.of(context).formatMonthYear(month),
        previousKey: const Key('calendar_week_previous'),
        previousLabel: tr('Previous month', 'Bulan sebelumnya'),
        onPrevious: _controller.previousWeek,
        nextKey: const Key('calendar_week_next'),
        nextLabel: tr('Next month', 'Bulan berikutnya'),
        onNext: _controller.nextWeek,
      );
    }
    final days = weekDays(_controller.weekStart);
    return PeriodBar(
      label: rangeLabel(days.first, days.last),
      previousKey: const Key('calendar_week_previous'),
      previousLabel: tr('Previous week', 'Minggu sebelumnya'),
      onPrevious: _controller.previousWeek,
      nextKey: const Key('calendar_week_next'),
      nextLabel: tr('Next week', 'Minggu berikutnya'),
      onNext: _controller.nextWeek,
    );
  }

  /// Leads to the page where the classes are entered.
  Widget _classesRow(BuildContext context, ClassesController classes) {
    final count = classes.current.length;
    return AppCard(
      isPlain: true,
      children: [
        ValueRow(
          key: const Key('calendar_classes'),
          icon: LucideIcons.graduationCap,
          label: tr('Class schedule', 'Jadwal kelas'),
          value: count == 0
              ? tr('Add', 'Isi')
              : tr('$count a week', '$count per minggu'),
          onTap: () => openClasses(context, classes),
        ),
      ],
    );
  }

  List<Widget> _content(BuildContext context) {
    final events = _controller.events;
    final eventsError = _controller.eventsError;
    final conflictsError = _controller.conflictsError;
    final connected = events?.connected ?? true;
    final hasDays =
        _isMonth ||
        events != null ||
        _classes.any((item) => !item.isEnded(_controller.weekStart));

    Widget note(String text) => PageItem(
      child: Text(
        text,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: context.jarvis.semanticWarning),
      ),
    );

    return [
      if (eventsError != null)
        PageItem(
          child: FailureCard(
            title: events?.connected ?? false
                ? tr(
                    'Could not refresh calendar',
                    'Kalender belum bisa diperbarui',
                  )
                : tr('Could not load calendar', 'Kalender belum bisa dimuat'),
            message: eventsError,
            retryKey: const Key('calendar_events_retry'),
            isRetrying: _controller.isLoadingEvents,
            onRetry: _controller.retryEvents,
          ),
        ),
      if (connected && conflictsError != null && conflictsError != eventsError)
        PageItem(
          child: FailureCard(
            title: tr(
              'Could not check for overlaps',
              'Acara bentrok belum bisa diperiksa',
            ),
            message: conflictsError,
            retryKey: const Key('calendar_conflicts_retry'),
            isRetrying: _controller.isLoadingConflicts,
            onRetry: _controller.retryConflicts,
          ),
        ),
      if (hasDays) ...[
        if (events?.warningText case final warning?) note(warning),
        if ((events?.items.length ?? 0) >= calendarEventLimit)
          note(
            tr(
              'Only the first $calendarEventLimit events are shown',
              'Hanya $calendarEventLimit acara pertama yang ditampilkan',
            ),
          ),
        if (_isMonth)
          _day(context, _controller.selectedDay, events)
        else
          for (final day in weekDays(_controller.weekStart))
            _day(context, day, events),
      ],
      if (events == null) ...[
        if (eventsError == null && !hasDays)
          Padding(
            padding: const EdgeInsets.all(40),
            child: Center(
              child: CircularProgressIndicator(
                semanticsLabel: tr('Loading', 'Memuat'),
              ),
            ),
          ),
      ] else if (!events.connected)
        PageItem(
          child: AppCard(
            title: tr(
              'No calendar connected',
              'Google Calendar belum terhubung',
            ),
            children: [
              EmptyText(
                tr(
                  'Your activities are kept in the app. Connect Google '
                      'Calendar under Connected Accounts in Profile to have '
                      'them there too.',
                  'Kegiatan Anda tersimpan di aplikasi. Hubungkan Google '
                      'Calendar di Pengaturan, bagian Aplikasi terhubung, '
                      'supaya masuk ke sana juga.',
                ),
              ),
            ],
          ),
        ),
    ];
  }

  Widget _day(
    BuildContext context,
    DateTime day,
    CalendarEventsSnapshot? events,
  ) {
    final now = _now;
    final isToday = day == _controller.today;
    final due = _due(day);
    final schedule = scheduleOf(day, _eventsOn(day), _classes);
    // The line of the present time comes before what has not begun.
    final next = !isToday
        ? -1
        : schedule.indexWhere(
            (entry) => switch (entry) {
              (:final event?, lesson: _) =>
                !event.allDay && event.start.isAfter(now),
              (event: _, :final lesson?) =>
                lesson.start > now.hour * 60 + now.minute,
              _ => false,
            },
          );
    final rows = [
      for (final (:event, :lesson) in schedule)
        if (event != null)
          _event(
            context,
            day,
            event,
            isOver: isToday && !event.allDay && !event.end.isAfter(now),
          )
        else if (lesson != null)
          TimetableRow.lesson(
            lesson,
            isOver: isToday && lesson.isOverAt(now),
            onTap: () =>
                openClassForm(context, widget.classesController!, item: lesson),
          ),
    ];

    return Padding(
      key: Key('calendar_day_${dayKey(day)}'),
      padding: EdgeInsets.only(
        bottom: schedule.isEmpty && due.isEmpty ? 0 : 12,
      ),
      child: AppCard(
        isPlain: true,
        title: dayHeading(day, _controller.today),
        trailing: schedule.isNotEmpty || due.isNotEmpty
            ? null
            : MutedText(tr('Nothing planned', 'Tidak ada jadwal')),
        children: [
          for (final (index, row) in rows.indexed) ...[
            if (index == next) NowLine(now),
            row,
          ],
          if (isToday && next < 0 && rows.isNotEmpty) NowLine(now),
          for (final task in due)
            TimetableRow(
              key: Key('calendar_task_${task.id}'),
              time: clockLabel(task.dueAt!.toLocal()),
              mark: Icon(
                LucideIcons.flag,
                size: 16,
                color: context.jarvis.semanticWarning,
              ),
              title: task.title,
              details: [
                TimetableDetail(
                  [
                    tr('Deadline', 'Tenggat'),
                    if (task.projectTag?.isNotEmpty ?? false) task.projectTag!,
                  ].join(' · '),
                ),
              ],
              onTap: () => widget.onOpenTask?.call(task),
            ),
        ],
      ),
    );
  }

  /// One line for each overlap of [event] that touches [day].
  List<String> _overlapLines(DateTime day, CalendarEventItem event) {
    final next = DateTime(day.year, day.month, day.day + 1);
    bool isThis(CalendarEventItem other) =>
        other.id == event.id && other.start.isAtSameMomentAs(event.start);
    final lines = <String>[];
    for (final conflict in _controller.conflicts) {
      final other = conflict.eventB;
      if (other == null ||
          !conflict.overlapStart.isBefore(next) ||
          !conflict.overlapEnd.isAfter(day)) {
        continue;
      }
      final String title;
      if (isThis(conflict.eventA)) {
        title = other.summary;
      } else if (isThis(other)) {
        title = conflict.eventA.summary;
      } else {
        continue;
      }
      lines.add(
        tr(
          'Overlaps with $title, ${conflict.overlapMinutes} min',
          'Bentrok dengan $title, ${conflict.overlapMinutes} menit',
        ),
      );
    }
    return lines;
  }

  Widget _event(
    BuildContext context,
    DateTime day,
    CalendarEventItem event, {
    required bool isOver,
  }) {
    final location = event.location?.trim() ?? '';
    final overlaps = _overlapLines(day, event);
    final own = event.own;
    final events = widget.eventsController;
    return TimetableRow(
      time: dayTimeLabel(event, day),
      mark: const EventMark(),
      title: event.summary,
      titleLines: 3,
      isOver: isOver,
      onTap: () => event is PhoneEventItem
          ? _openPhone(event)
          : own != null && events != null
          ? _openEvent(events, item: own)
          : showCalendarEventSheet(context, event, openUrl: widget.openUrl),
      details: [
        if (location.isNotEmpty) TimetableDetail(location),
        if (own?.sync == EventSync.waiting)
          TimetableDetail(
            tr('Not in Google Calendar yet', 'Belum masuk ke Google Calendar'),
          )
        else if (own?.sync == EventSync.refused)
          TimetableDetail(
            tr('Refused by Google Calendar', 'Ditolak Google Calendar'),
            color: context.jarvis.semanticWarning,
          ),
        for (final line in [
          ...overlaps.take(_overlapLineLimit),
          if (overlaps.length > _overlapLineLimit)
            tr(
              '+${overlaps.length - _overlapLineLimit} more',
              '+${overlaps.length - _overlapLineLimit} lagi',
            ),
        ])
          TimetableDetail(line, color: context.jarvis.semanticWarning),
      ],
    );
  }
}

enum _NewEntry { event, lesson }

/// Asks what is to be added.
class _NewEntrySheet extends StatelessWidget {
  const _NewEntrySheet();

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (entry, icon, title, subtitle) in [
            (
              _NewEntry.event,
              LucideIcons.calendarDays,
              tr('Activity', 'Kegiatan'),
              tr(
                'A meeting, an appointment, a training',
                'Rapat, janji temu, latihan',
              ),
            ),
            (
              _NewEntry.lesson,
              LucideIcons.graduationCap,
              tr('Class', 'Kelas'),
              tr('Every week in a semester', 'Tiap minggu selama semester'),
            ),
          ])
            AppRow(
              key: Key('calendar_add_${entry.name}'),
              leading: IconBubble(icon, JarvisHue.blue, size: 36),
              title: title,
              subtitle: subtitle,
              onTap: () => Navigator.of(context).pop(entry),
            ),
        ],
      ),
    ),
  );
}

/// A day of the month, with a dot for each thing that takes place.
class _MonthCell extends StatelessWidget {
  const _MonthCell({
    super.key,
    required this.day,
    required this.marks,
    required this.isSelected,
    required this.isToday,
    required this.onTap,
  });

  static const _markLimit = 3;

  final DateTime day;
  final List<Color> marks;
  final bool isSelected;
  final bool isToday;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final radius = BorderRadius.circular(JarvisRadii.input);
    final count = marks.length;
    final date = MaterialLocalizations.of(context).formatFullDate(day);
    return Semantics(
      button: true,
      selected: isSelected,
      label: count == 0
          ? date
          : tr(
              '$date, $count ${count == 1 ? 'entry' : 'entries'}',
              '$date, $count jadwal',
            ),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Container(
          constraints: const BoxConstraints(minHeight: 50),
          margin: const EdgeInsets.all(1.5),
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
          foregroundDecoration: isToday && !isSelected
              ? BoxDecoration(
                  border: Border.all(color: tokens.brandAccent, width: 2),
                  borderRadius: radius,
                )
              : null,
          decoration: BoxDecoration(
            // The fuller the day, the deeper the colour.
            color: isSelected
                ? tokens.brandAccent
                : count > 0
                ? tokens.brandAccent.withValues(
                    alpha: 0.05 + 0.05 * min(count, _markLimit),
                  )
                : null,
            borderRadius: radius,
          ),
          child: Column(
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${day.day}',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: isSelected
                        ? tokens.brandOnAccent
                        : tokens.textPrimary,
                    fontWeight: isToday ? FontWeight.w700 : null,
                  ),
                ),
              ),
              const SizedBox(height: 5),
              SizedBox(
                height: 6,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: 3,
                  children: [
                    for (final mark in marks.take(_markLimit))
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isSelected ? tokens.brandOnAccent : mark,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
