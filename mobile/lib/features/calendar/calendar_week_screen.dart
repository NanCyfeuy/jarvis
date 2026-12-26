import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/class_item.dart';
import '../../core/models/domain_models.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/failure_card.dart';
import '../classes/class_labels.dart';
import '../classes/classes_controller.dart';
import '../classes/classes_screen.dart';
import '../tasks/task_labels.dart';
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
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return Scaffold(
      backgroundColor: tokens.bgCanvas,
      appBar: AppBar(title: Text(tr('Calendar', 'Kalender'))),
      body: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([
            _controller,
            widget.classesController,
          ]),
          builder: (context, _) => RefreshIndicator(
            color: tokens.brandAccent,
            onRefresh: _refresh,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(
                JarvisSpacing.screenHorizontal,
                8,
                JarvisSpacing.screenHorizontal,
                20,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(context),
                  if (widget.classesController case final classes?) ...[
                    const SizedBox(height: 4),
                    _classesRow(context, classes),
                  ],
                  ..._content(context),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final days = weekDays(_controller.weekStart);
    return Column(
      children: [
        Row(
          children: [
            _weekButton(
              'calendar_week_previous',
              tr('Previous week', 'Minggu sebelumnya'),
              Icons.chevron_left,
              _controller.previousWeek,
            ),
            Expanded(
              child: Text(
                rangeLabel(days.first, days.last),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            _weekButton(
              'calendar_week_next',
              tr('Next week', 'Minggu berikutnya'),
              Icons.chevron_right,
              _controller.nextWeek,
            ),
          ],
        ),
        if (!_controller.isCurrentWeek)
          TextButton(
            key: const Key('calendar_week_today'),
            onPressed: _controller.currentWeek,
            style: TextButton.styleFrom(
              minimumSize: const Size.square(JarvisSpacing.minTouchTarget),
              tapTargetSize: MaterialTapTargetSize.padded,
              visualDensity: VisualDensity.standard,
            ),
            child: Text(tr('Today', 'Hari ini')),
          ),
      ],
    );
  }

  /// Leads to the page where the classes are entered.
  Widget _classesRow(BuildContext context, ClassesController classes) {
    final count = classes.current.length;
    return AppCard(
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

  Widget _weekButton(
    String key,
    String tooltip,
    IconData icon,
    VoidCallback onPressed,
  ) {
    return IconButton(
      key: Key(key),
      tooltip: tooltip,
      icon: Icon(icon),
      onPressed: onPressed,
      visualDensity: VisualDensity.standard,
      constraints: const BoxConstraints(
        minWidth: JarvisSpacing.minTouchTarget,
        minHeight: JarvisSpacing.minTouchTarget,
      ),
    );
  }

  List<Widget> _content(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final events = _controller.events;
    final eventsError = _controller.eventsError;
    final conflictsError = _controller.conflictsError;
    final connected = events?.connected ?? true;
    final hasDays =
        (events?.connected ?? false) ||
        _classes.any((item) => !item.isEnded(_controller.weekStart));
    const gap = SizedBox(height: JarvisSpacing.sectionGap);

    Widget note(String text) => Text(
      text,
      style: textTheme.bodySmall?.copyWith(color: tokens.semanticWarning),
    );

    return [
      if (eventsError != null) ...[
        gap,
        FailureCard(
          title:
              tr('Could not ${events?.connected ?? false ? 'refresh' : 'load'} calendar', 'Kalender belum bisa ${events?.connected ?? false ? 'diperbarui' : 'dimuat'}'),
          message: eventsError,
          retryKey: const Key('calendar_events_retry'),
          isRetrying: _controller.isLoadingEvents,
          onRetry: _controller.retryEvents,
        ),
      ],
      if (connected &&
          conflictsError != null &&
          conflictsError != eventsError) ...[
        gap,
        FailureCard(
          title: tr('Could not check for overlaps', 'Acara bentrok belum bisa diperiksa'),
          message: conflictsError,
          retryKey: const Key('calendar_conflicts_retry'),
          isRetrying: _controller.isLoadingConflicts,
          onRetry: _controller.retryConflicts,
        ),
      ],
      if (hasDays) ...[
        if (events?.warning?.trim().isNotEmpty ?? false) ...[
          gap,
          note(events!.warning!.trim()),
        ],
        if ((events?.items.length ?? 0) >= calendarEventLimit) ...[
          gap,
          note(tr('Only the first $calendarEventLimit events are shown', 'Hanya $calendarEventLimit acara pertama yang ditampilkan')),
        ],
        for (final day in weekDays(_controller.weekStart))
          _day(context, day, events),
      ],
      if (events == null) ...[
        if (eventsError == null && !hasDays) ...[
          const SizedBox(height: 48),
          Center(
            child: CircularProgressIndicator(semanticsLabel: tr('Loading', 'Memuat')),
          ),
        ],
      ] else if (!events.connected) ...[
        const SizedBox(height: 32),
        Text(
          tr('No calendar connected', 'Belum ada kalender yang terhubung'),
          textAlign: TextAlign.center,
          style: textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Text(
          tr('Add your calendar under Connected Accounts in Profile.', 'Hubungkan kalender Anda di Pengaturan, bagian Aplikasi terhubung.'),
          textAlign: TextAlign.center,
          style: textTheme.bodyMedium?.copyWith(color: tokens.textSecondary),
        ),
      ],
    ];
  }

  Widget _day(
    BuildContext context,
    DateTime day,
    CalendarEventsSnapshot? events,
  ) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final schedule = scheduleOf(
      day,
      (events?.items ?? const <CalendarEventItem>[]).where(
        (event) => event.isOn(day),
      ),
      _classes,
    );
    String two(int value) => value.toString().padLeft(2, '0');

    return Padding(
      key: Key('calendar_day_${day.year}-${two(day.month)}-${two(day.day)}'),
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            dayHeading(day, _controller.today),
            style: textTheme.titleSmall?.copyWith(
              color: day == _controller.today
                  ? tokens.brandAccent
                  : tokens.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          if (schedule.isEmpty)
            Text(
              events?.connected ?? false
                  ? tr('No events', 'Tidak ada acara')
                  : tr('No classes', 'Tidak ada kuliah'),
              style: textTheme.bodySmall?.copyWith(color: tokens.textMuted),
            ),
          for (final (:event, :lesson) in schedule)
            if (event != null)
              _event(context, day, event)
            else if (lesson != null)
              _lesson(context, lesson),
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
      lines.add(tr('Overlaps with $title, ${conflict.overlapMinutes} min', 'Bentrok dengan $title, ${conflict.overlapMinutes} menit'));
    }
    return lines;
  }

  Widget _event(BuildContext context, DateTime day, CalendarEventItem event) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final location = event.location?.trim() ?? '';
    final overlaps = _overlapLines(day, event);

    return _entry(
      context,
      time: dayTimeLabel(event, day),
      onTap: () =>
          showCalendarEventSheet(context, event, openUrl: widget.openUrl),
      children: [
        Text(
          event.summary,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: textTheme.bodyMedium?.copyWith(
            color: tokens.textPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (location.isNotEmpty) ..._place(context, location),
        for (final line in [
          ...overlaps.take(_overlapLineLimit),
          if (overlaps.length > _overlapLineLimit)
            tr('+${overlaps.length - _overlapLineLimit} more', '+${overlaps.length - _overlapLineLimit} lagi'),
        ]) ...[
          const SizedBox(height: 4),
          Text(
            line,
            style: textTheme.bodySmall?.copyWith(
              color: tokens.semanticWarning,
            ),
          ),
        ],
      ],
    );
  }

  Widget _lesson(BuildContext context, ClassItem lesson) {
    final place = lesson.place ?? '';
    return _entry(
      context,
      time: formatClassTime(lesson),
      onTap: () => openClassForm(
        context,
        widget.classesController!,
        item: lesson,
      ),
      children: [
        HueTag(lesson.course, courseHue(lesson.course)),
        if (place.isNotEmpty) ..._place(context, place),
      ],
    );
  }

  List<Widget> _place(BuildContext context, String place) => [
    const SizedBox(height: 2),
    Text(
      place,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(
        context,
      ).textTheme.bodySmall?.copyWith(color: context.jarvis.textMuted),
    ),
  ];

  /// The card of an event or a class.
  Widget _entry(
    BuildContext context, {
    required String time,
    required VoidCallback onTap,
    required List<Widget> children,
  }) {
    final tokens = context.jarvis;
    final radius = BorderRadius.circular(JarvisRadii.card);
    return Padding(
      padding: const EdgeInsets.only(bottom: JarvisSpacing.buttonGap),
      child: Material(
        color: tokens.bgSurface,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: tokens.borderSubtle),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: JarvisSpacing.minTouchTarget,
            ),
            child: Padding(
              padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    time,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: tokens.brandAccent,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 4),
                  ...children,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
