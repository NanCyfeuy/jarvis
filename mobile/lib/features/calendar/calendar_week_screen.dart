import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/theme.dart';
import '../../shared/widgets/failure_card.dart';
import 'calendar_event_sheet.dart';
import 'calendar_labels.dart';
import 'calendar_week_controller.dart';

const _overlapLineLimit = 3;

class CalendarWeekScreen extends StatefulWidget {
  const CalendarWeekScreen({
    super.key,
    required this.apiClient,
    this.now,
    this.openUrl = openInExternalApp,
  });

  final JarvisApiClient apiClient;
  final DateTime Function()? now;
  final OpenExternalUrl openUrl;

  @override
  State<CalendarWeekScreen> createState() => _CalendarWeekScreenState();
}

class _CalendarWeekScreenState extends State<CalendarWeekScreen> {
  late final CalendarWeekController _controller;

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
          listenable: _controller,
          builder: (context, _) => RefreshIndicator(
            color: tokens.brandAccent,
            onRefresh: _controller.load,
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
                children: [_header(context), ..._content(context)],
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
      if (events == null) ...[
        if (eventsError == null) ...[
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
      ] else ...[
        if (events.warning?.trim().isNotEmpty ?? false) ...[
          gap,
          note(events.warning!.trim()),
        ],
        if (events.items.length >= calendarEventLimit) ...[
          gap,
          note(tr('Only the first $calendarEventLimit events are shown', 'Hanya $calendarEventLimit acara pertama yang ditampilkan')),
        ],
        for (final day in weekDays(_controller.weekStart))
          _day(context, day, events.items),
      ],
    ];
  }

  Widget _day(
    BuildContext context,
    DateTime day,
    List<CalendarEventItem> items,
  ) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final events = items.where((event) => event.isOn(day)).toList()
      ..sort((a, b) {
        if (a.allDay != b.allDay) {
          return a.allDay ? -1 : 1;
        }
        final byStart = a.start.compareTo(b.start);
        return byStart != 0 ? byStart : a.summary.compareTo(b.summary);
      });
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
          if (events.isEmpty)
            Text(
              tr('No events', 'Tidak ada acara'),
              style: textTheme.bodySmall?.copyWith(color: tokens.textMuted),
            ),
          for (final event in events) _event(context, day, event),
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
          onTap: () => showCalendarEventSheet(
            context,
            event,
            openUrl: widget.openUrl,
          ),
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
                    dayTimeLabel(event, day),
                    style: textTheme.labelSmall?.copyWith(
                      color: tokens.brandAccent,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    event.summary,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (location.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      location,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.textMuted,
                      ),
                    ),
                  ],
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
              ),
            ),
          ),
        ),
      ),
    );
  }
}
