import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/notifications/alarm_plan.dart';
import '../../core/notifications/reminder_notification_service.dart';
import '../../core/notifications/routine_alerts.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/list_page.dart';
import '../calendar/calendar_labels.dart';
import '../classes/timetable.dart';
import '../profile/suggestions_page.dart';
import 'alarm_series.dart';
import 'alarm_sources.dart';

/// Everything that will ring on this phone, by day, and what should ring but
/// will not.
class AlarmsScreen extends StatefulWidget {
  const AlarmsScreen({
    super.key,
    required this.scheduler,
    required this.sources,
    required this.onRefresh,
    this.clock = DateTime.now,
  });

  final ReminderNotificationScheduler scheduler;
  final AlarmSources sources;

  /// Loads everything that has alarms, which also sets them again.
  final Future<void> Function() onRefresh;
  final DateTime Function() clock;

  @override
  State<AlarmsScreen> createState() => _AlarmsScreenState();
}

class _AlarmsScreenState extends State<AlarmsScreen>
    with WidgetsBindingObserver {
  AlarmPlan? _plan;
  late final Listenable _changes = widget.sources.changes;
  bool _isReading = false;
  bool _readsAgain = false;
  bool _isRefreshing = false;
  final Set<String> _busy = <String>{};

  /// Reads the plan again once the next alarm has rung.
  Timer? _afterNext;

  AlarmSources get _sources => widget.sources;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _changes.addListener(_read);
    // Loading tells the pages below at once, which is not possible in a build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _refresh();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _changes.removeListener(_read);
    _afterNext?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // The user may come back from the settings of the phone.
      _refresh();
    }
  }

  Future<void> _refresh() async {
    if (_isRefreshing) {
      return;
    }
    _isRefreshing = true;
    try {
      await widget.onRefresh();
    } finally {
      _isRefreshing = false;
    }
    await _read();
  }

  Future<void> _read() async {
    if (_isReading) {
      _readsAgain = true;
      return;
    }
    _isReading = true;
    AlarmPlan? plan;
    do {
      _readsAgain = false;
      plan = await widget.scheduler.readPlan(now: widget.clock());
    } while (_readsAgain && mounted);
    _isReading = false;
    if (!mounted) {
      return;
    }
    setState(() => _plan = plan);
    _afterNext?.cancel();
    final next = plan.alarms.firstOrNull?.time;
    if (next != null) {
      _afterNext = Timer(
        next.difference(widget.clock()) + const Duration(seconds: 1),
        _read,
      );
    }
  }

  Future<void> _allow() async {
    await widget.scheduler.requestPermissionOrOpenSettings();
    await _refresh();
  }

  Future<void> _allowExact() async {
    await widget.scheduler.requestExactAlarms();
    await _refresh();
  }

  Future<void> _switchOff(AlarmSeries series, AlarmOwner owner) async {
    final payload = series.next.payload;
    final name = series.next.name;
    final messenger = ScaffoldMessenger.of(context);
    void report(String text, {SnackBarAction? action}) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), action: action, persist: false),
      );
    final failed = tr('That did not work.', 'Belum berhasil.');

    setState(() => _busy.add(payload));
    final isOff = await owner.setOn!(false);
    if (mounted) {
      setState(() => _busy.remove(payload));
    }
    if (!isOff) {
      report(owner.error?.call() ?? failed);
      return;
    }
    report(
      tr('“$name” no longer rings.', '“$name” tidak akan berbunyi.'),
      action: SnackBarAction(
        label: tr('Undo', 'Urungkan'),
        onPressed: () async {
          if (!await owner.setOn!(true)) {
            report(owner.error?.call() ?? failed);
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    return ListPage(
      title: tr('Reminders', 'Pengingat'),
      children: plan == null
          ? const [
              Padding(
                padding: EdgeInsets.all(28),
                child: Center(child: CircularProgressIndicator()),
              ),
            ]
          : _buildPlan(plan),
    );
  }

  List<Widget> _buildPlan(AlarmPlan plan) {
    final now = widget.clock();
    final series = alarmSeriesOf(
      [
        for (final alarm in plan.alarms)
          if (!alarm.payload.startsWith(kRoutineAlertPayloadPrefix)) alarm,
        ..._sources.routineAlarms(now, isAllowed: plan.isAllowed),
      ]..sort((a, b) {
        final (first, second) = (a.time, b.time);
        return first == null || second == null
            ? (first == null ? 1 : 0) - (second == null ? 1 : 0)
            : first.compareTo(second);
      }),
    );
    final byDay = <DateTime, List<AlarmSeries>>{};
    final withoutTime = <AlarmSeries>[];
    for (final item in series) {
      final time = item.next.time;
      (time == null ? withoutTime : byDay[dayOf(time)] ??= []).add(item);
    }
    final missing = series.where((item) => !item.isSet).length;
    final level = _sources.profile.preferences?.proactivityLevel;
    final hasSummary = plan.isSupported && level != null && level != 'quiet';
    return [
      ..._buildNotices(plan, missing),
      if (series.isEmpty)
        AppCard(
          title: tr('Nothing will ring', 'Tidak ada yang akan berbunyi'),
          children: [
            EmptyText(
              tr(
                'Set a reminder in a task, a note, a habit, a class, a '
                    'workout, a debt or a subscription, or ask $assistantName.',
                'Pasang pengingat di tugas, catatan, kebiasaan, jadwal '
                    'kuliah, olahraga, utang, atau langganan, atau minta ke $assistantName.',
              ),
            ),
          ],
        ),
      for (final MapEntry(key: day, value: items) in byDay.entries)
        AppCard(
          key: Key('alarms_day_${dayKey(day)}'),
          isPlain: true,
          title: dayHeading(day, now),
          children: [for (final item in items) _buildRow(plan, item)],
        ),
      if (hasSummary || withoutTime.isNotEmpty)
        AppCard(
          isPlain: true,
          title: tr('Without a fixed time', 'Tanpa jam tetap'),
          children: [
            for (final item in withoutTime) _buildRow(plan, item),
            if (hasSummary) _buildSummary(plan),
          ],
        ),
    ];
  }

  List<Widget> _buildNotices(AlarmPlan plan, int missing) => [
    if (!plan.isSupported)
      NoticeCard(
        icon: LucideIcons.bellOff,
        hue: JarvisHue.orange,
        title: tr(
          'This device cannot ring',
          'Perangkat ini tidak bisa berbunyi',
        ),
        subtitle: tr(
          'Reminders ring on an Android phone.',
          'Pengingat berbunyi di HP Android.',
        ),
      )
    else if (!plan.isAllowed)
      NoticeCard(
        key: const Key('alarms_blocked'),
        icon: LucideIcons.bellOff,
        hue: JarvisHue.orange,
        title: tr('Notifications are off', 'Notifikasi belum diizinkan'),
        subtitle: tr(
          'Nothing below will ring',
          'Semua di bawah ini tidak akan berbunyi',
        ),
        action: tr('Allow', 'Izinkan'),
        actionKey: const Key('alarms_allow'),
        onAction: _allow,
      )
    else ...[
      if (!plan.isExact)
        NoticeCard(
          key: const Key('alarms_inexact'),
          icon: LucideIcons.clockAlert,
          hue: JarvisHue.orange,
          title: tr(
            'Exact alarms are off',
            'Alarm tepat waktu belum diizinkan',
          ),
          subtitle: tr(
            'Reminders can ring late',
            'Pengingat bisa terlambat berbunyi',
          ),
          action: tr('Allow', 'Izinkan'),
          actionKey: const Key('alarms_allow_exact'),
          onAction: _allowExact,
        ),
      if (!plan.isReadable)
        NoticeCard(
          icon: LucideIcons.circleAlert,
          hue: JarvisHue.orange,
          title: tr('Could not be checked', 'Tidak bisa diperiksa'),
          subtitle: tr(
            'The phone did not tell which alarms are set',
            'HP tidak memberi tahu alarm mana yang terpasang',
          ),
          action: tr('Try again', 'Coba lagi'),
          onAction: _refresh,
        )
      else if (missing > 0)
        NoticeCard(
          key: const Key('alarms_missing'),
          icon: LucideIcons.bellOff,
          hue: JarvisHue.orange,
          title: tr('$missing not set', '$missing belum terpasang'),
          subtitle: plan.isFull
              ? tr(
                  '$assistantName sets at most $kMaxReminderAlarms at once. The rest '
                      'follows as others have rung.',
                  '$assistantName memasang paling banyak $kMaxReminderAlarms sekaligus. '
                      'Sisanya menyusul setelah yang lain berbunyi.',
                )
              : null,
          action: tr('Set again', 'Pasang lagi'),
          actionKey: const Key('alarms_set_again'),
          onAction: _refresh,
        ),
    ],
    if (_sources.isOutdated)
      NoticeCard(
        icon: LucideIcons.cloudOff,
        hue: JarvisHue.orange,
        title: tr('Not everything was loaded', 'Belum semua dimuat'),
        subtitle: tr(
          'The list shows what is set on this phone',
          'Daftar ini berisi yang terpasang di HP',
        ),
        action: tr('Try again', 'Coba lagi'),
        actionKey: const Key('alarms_retry'),
        onAction: _refresh,
      ),
  ];

  Widget _buildRow(AlarmPlan plan, AlarmSeries series) {
    final alarm = series.next;
    final owner = _sources.ownerOf(context, series);
    final time = alarm.time;
    final setOn = owner.setOn;
    final warning = !plan.isReadable || series.isSet
        ? null
        : !plan.isAllowed
        ? tr('Will not ring', 'Tidak akan berbunyi')
        : series.isPartlySet
        ? tr('Later ones are not set yet', 'Yang berikutnya belum terpasang')
        : tr('Not set on this phone', 'Belum terpasang di HP ini');
    return TimetableRow(
      key: Key('alarm_${alarm.payload.split('\n').first}'),
      time: time == null ? '–' : formatTime(time),
      mark: Icon(
        warning == null ? owner.icon : LucideIcons.bellOff,
        size: 16,
        color: warning == null
            ? owner.hue.foreground(context)
            : context.jarvis.semanticWarning,
      ),
      title: alarm.name,
      details: [
        TimetableDetail(owner.details.join(' · ')),
        if (warning != null)
          TimetableDetail(warning, color: context.jarvis.semanticWarning),
      ],
      trailing: setOn == null
          ? null
          : Semantics(
              label: tr('Ring for ${alarm.name}', 'Bunyikan ${alarm.name}'),
              child: Switch(
                key: Key('alarm_switch_${alarm.payload.split('\n').first}'),
                value: !_busy.contains(alarm.payload),
                onChanged: _busy.contains(alarm.payload)
                    ? null
                    : (_) => _switchOff(series, owner),
              ),
            ),
      onTap: owner.open,
    );
  }

  /// Shown by the work in the background, so it has no alarm.
  Widget _buildSummary(AlarmPlan plan) => TimetableRow(
    key: const Key('alarm_daily_summary'),
    time: '–',
    mark: Icon(
      plan.isAllowed ? LucideIcons.sunrise : LucideIcons.bellOff,
      size: 16,
      color: plan.isAllowed
          ? JarvisHue.blue.foreground(context)
          : context.jarvis.semanticWarning,
    ),
    title: tr('Daily summary', 'Ringkasan harian'),
    details: [
      TimetableDetail(
        tr(
          'Once a day, when the phone lets $assistantName work',
          'Sekali sehari, saat HP memberi $assistantName giliran bekerja',
        ),
      ),
      if (!plan.isAllowed)
        TimetableDetail(
          tr('Will not be shown', 'Tidak akan muncul'),
          color: context.jarvis.semanticWarning,
        ),
    ],
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SuggestionsPage(controller: _sources.profile),
      ),
    ),
  );
}
