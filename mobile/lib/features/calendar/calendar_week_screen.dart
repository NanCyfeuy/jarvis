import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/class_item.dart';
import '../../core/models/domain_models.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/failure_card.dart';
import '../../shared/widgets/list_page.dart';
import '../classes/class_labels.dart';
import '../classes/classes_controller.dart';
import '../classes/classes_screen.dart';
import '../classes/timetable.dart';
import 'calendar_event_sheet.dart';
import 'calendar_labels.dart';
import 'calendar_week_controller.dart';

const _overlapLineLimit = 3;

class CalendarWeekScreen extends StatefulWidget {
  const CalendarWeekScreen({
    super.key,
    required this.apiClient,
    this.classesController,
    this.now,
    this.openUrl = openInExternalApp,
  });

  final JarvisApiClient apiClient;

  /// Without it, only the events are shown.
  final ClassesController? classesController;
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

  Future<void> _refresh() => Future.wait<void>([
    _controller.load(),
    ?widget.classesController?.load(),
  ]);

  @override
  void initState() {
    super.initState();
    _controller = CalendarWeekController(
      apiClient: widget.apiClient,
      now: widget.now,
    )..load();
    // Moves the line of the present time.
    _minutes = Timer.periodic(
      const Duration(minutes: 1),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _minutes.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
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
        listenable: Listenable.merge([_controller, widget.classesController]),
        builder: (context, _) => RefreshIndicator(
          color: context.jarvis.brandAccent,
          onRefresh: _refresh,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(top: 4, bottom: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(),
                if (widget.classesController case final classes?)
                  _classesRow(context, classes),
                const SizedBox(height: 12),
                ..._content(context),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _header() {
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
          label: tr('Class schedule', 'Jadwal kuliah'),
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
        (events?.connected ?? false) ||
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
        if (events?.warning?.trim() case final warning? when warning.isNotEmpty)
          note(warning),
        if ((events?.items.length ?? 0) >= calendarEventLimit)
          note(
            tr(
              'Only the first $calendarEventLimit events are shown',
              'Hanya $calendarEventLimit acara pertama yang ditampilkan',
            ),
          ),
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
              'Belum ada kalender yang terhubung',
            ),
            children: [
              EmptyText(
                tr(
                  'Add your calendar under Connected Accounts in Profile.',
                  'Hubungkan kalender Anda di Pengaturan, bagian Aplikasi '
                      'terhubung.',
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
    final schedule = scheduleOf(
      day,
      (events?.items ?? const <CalendarEventItem>[]).where(
        (event) => event.isOn(day),
      ),
      _classes,
    );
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
    String two(int value) => value.toString().padLeft(2, '0');

    return Padding(
      key: Key('calendar_day_${day.year}-${two(day.month)}-${two(day.day)}'),
      padding: EdgeInsets.only(bottom: schedule.isEmpty ? 0 : 12),
      child: AppCard(
        isPlain: true,
        title: dayHeading(day, _controller.today),
        trailing: schedule.isNotEmpty
            ? null
            : MutedText(
                events?.connected ?? false
                    ? tr('No events', 'Tidak ada acara')
                    : tr('No classes', 'Tidak ada kuliah'),
              ),
        children: [
          for (final (index, row) in rows.indexed) ...[
            if (index == next) NowLine(now),
            row,
          ],
          if (isToday && next < 0 && rows.isNotEmpty) NowLine(now),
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
    return TimetableRow(
      time: dayTimeLabel(event, day),
      mark: const EventMark(),
      title: event.summary,
      titleLines: 3,
      isOver: isOver,
      onTap: () =>
          showCalendarEventSheet(context, event, openUrl: widget.openUrl),
      details: [
        if (location.isNotEmpty) TimetableDetail(location),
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
