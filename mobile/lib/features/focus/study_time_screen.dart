import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/focus_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/bar_columns.dart';
import '../../shared/widgets/list_page.dart';
import '../finance/activity_widgets.dart' show MeterRow;
import '../finance/finance_ui.dart' show QuietBar, SheetBody, showFinanceSheet;
import '../tasks/confirm_delete_dialog.dart';
import '../tasks/task_labels.dart';
import 'focus_controller.dart';
import 'focus_labels.dart';

/// How long the user studied, and what for.
class StudyTimeScreen extends StatefulWidget {
  const StudyTimeScreen({
    super.key,
    required this.controller,
    this.showsClassHint = true,
  });

  final FocusController controller;

  /// Off when the schedule is hidden on the page with all features.
  final bool showsClassHint;

  @override
  State<StudyTimeScreen> createState() => _StudyTimeScreenState();
}

class _StudyTimeScreenState extends State<StudyTimeScreen> {
  FocusController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    // After this frame, because the page below listens as well.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _controller.loadStats();
      }
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final stats = _controller.stats;
      final error = _controller.statsError;
      return ListPage(
        title: tr('Study time', 'Jam belajar'),
        button: MainButton(
          key: const Key('study_start'),
          label: tr('Start to focus', 'Mulai fokus'),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        children: [
          SegmentBar(
            segments: [
              for (final period in FocusPeriod.values)
                (key: Key('study_${period.name}'), label: periodName(period)),
            ],
            selected: _controller.period.index,
            onSelect: (index) =>
                _controller.showPeriod(FocusPeriod.values[index]),
          ),
          if (error != null)
            NoticeCard(
              icon: LucideIcons.circleAlert,
              hue: JarvisHue.red,
              title: tr('Something went wrong', 'Ada yang gagal'),
              subtitle: error,
              action: tr('Try again', 'Coba lagi'),
              actionKey: const Key('study_retry'),
              onAction: _controller.loadStats,
            )
          else if (stats == null)
            const Padding(
              padding: EdgeInsets.all(28),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (stats != null) ..._buildStats(context, stats),
        ],
      );
    },
  );

  List<Widget> _buildStats(BuildContext context, FocusStats stats) {
    if (!stats.hasStart) {
      return [
        Text(
          widget.showsClassHint
              ? tr(
                  'No semester has started. Add one in the class schedule.',
                  'Belum ada semester yang mulai. Tambahkan di jadwal kelas.',
                )
              : tr('No semester has started.', 'Belum ada semester yang mulai.'),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ];
    }
    final longest = stats.courses.firstOrNull?.minutes ?? 0;
    return [
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(switch (stats.period) {
            FocusPeriod.week => tr('This week', 'Minggu ini'),
            FocusPeriod.month => tr('This month', 'Bulan ini'),
            FocusPeriod.semester => stats.semester ?? '',
          }, style: Theme.of(context).textTheme.bodySmall),
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.4,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                formatMinutes(stats.minutes),
                key: const Key('study_total'),
                style: Theme.of(
                  context,
                ).textTheme.displaySmall?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
      if (stats.minutes == 0)
        Text(
          tr(
            'Finish a focus session. Its time then shows up here.',
            'Selesaikan satu sesi fokus. Waktunya lalu muncul di sini.',
          ),
          style: Theme.of(context).textTheme.bodyMedium,
        )
      else ...[
        BarColumns(
          bars: [
            for (final bucket in stats.buckets) _bar(stats.period, bucket),
          ],
          format: (minutes) => formatMinutes(minutes.round()),
        ),
        AppCard(
          isPlain: true,
          title: tr('By category', 'Per kategori'),
          children: [
            for (final (:course, :minutes) in stats.courses)
              MeterRow(
                title: course ?? tr('Without a category', 'Tanpa kategori'),
                value: Text(
                  formatMinutes(minutes),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                bar: QuietBar(
                  part: longest == 0 ? 0 : minutes / longest,
                  color: (course == null ? JarvisHue.grey : courseHue(course))
                      .foreground(context),
                ),
              ),
          ],
        ),
        AppCard(
          isPlain: true,
          title: tr('Last sessions', 'Sesi terakhir'),
          children: [for (final work in stats.recent) _buildWork(work)],
        ),
      ],
    ];
  }

  ({String label, String name, double value}) _bar(
    FocusPeriod period,
    FocusBucket bucket,
  ) {
    final (:start, :end, :minutes) = bucket;
    final days = '${start.day}–${end.day}';
    final (label, name) = switch (period) {
      FocusPeriod.week => (
        weekdayShort(start.weekday),
        weekdayName(start.weekday),
      ),
      FocusPeriod.month => (days, '$days ${monthName(start.month)}'),
      FocusPeriod.semester => (monthShort(start.month), monthName(start.month)),
    };
    return (label: label, name: name, value: minutes.toDouble());
  }

  String _nameOf(FocusWork work) =>
      work.title ?? work.course ?? tr('Focus', 'Fokus');

  /// Shows the sessions of [work], from which one can be deleted.
  Future<void> _openWork(FocusWork work) async {
    final session = await showFinanceSheet<DoneSession>(
      context,
      (sheetContext) => SheetBody(
        title: _nameOf(work),
        children: [
          for (final session in work.sessions)
            AppRow(
              padding: EdgeInsets.zero,
              title: formatTime(session.start),
              subtitle: formatMinutes(session.minutes),
              keepsTrailing: true,
              trailing: IconButton(
                key: Key('study_delete_${session.id}'),
                tooltip: tr('Delete', 'Hapus'),
                onPressed: () => Navigator.of(sheetContext).pop(session),
                icon: Icon(
                  LucideIcons.trash2,
                  size: 20,
                  color: sheetContext.jarvis.textMuted,
                ),
              ),
            ),
        ],
      ),
    );
    if (session == null || !mounted) {
      return;
    }
    final isSure = await confirmDelete(
      context,
      kind: tr('session', 'sesi'),
      name:
          '${_nameOf(work)}, ${formatTime(session.start)}, '
          '${formatMinutes(session.minutes)}',
    );
    if (!isSure || !mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    if (!await _controller.deleteSession(session.id)) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(_controller.errorMessage ?? '')));
    }
  }

  Widget _buildWork(FocusWork work) {
    final course = work.course;
    final sessions = work.sessions.length;
    return AppRow(
      key: Key('study_work_${work.sessions.first.id}'),
      onTap: () => _openWork(work),
      leading: IconBubble(
        LucideIcons.timer,
        course == null ? JarvisHue.grey : courseHue(course),
      ),
      title: _nameOf(work),
      subtitle: [
        if (work.title != null) ?course,
        formatDay(work.day),
        tr(
          sessions == 1 ? '1 session' : '$sessions sessions',
          '$sessions sesi',
        ),
      ].join(' · '),
      trailing: MutedText(formatMinutes(work.minutes)),
    );
  }
}
