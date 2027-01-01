import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/statistics.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/list_page.dart';
import '../finance/activity_widgets.dart' show MeterRow;
import '../finance/finance_ui.dart' show QuietBar, SheetBody, showFinanceSheet;
import 'statistics_labels.dart';
import 'statistics_overview_controller.dart';

/// Two kinds of days next to each other, over everything the app knows.
class StatisticsOverviewScreen extends StatefulWidget {
  const StatisticsOverviewScreen({
    super.key,
    required this.controller,
    required this.onAsk,
    this.showsClassHint = true,
  });

  final StatisticsOverviewController controller;

  /// Opens the chat and sends the text.
  final ValueChanged<String> onAsk;

  /// Off when the schedule is hidden on the page with all features.
  final bool showsClassHint;

  @override
  State<StatisticsOverviewScreen> createState() =>
      _StatisticsOverviewScreenState();
}

class _StatisticsOverviewScreenState extends State<StatisticsOverviewScreen> {
  StatisticsOverviewController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    unawaited(_controller.load());
  }

  /// Shows what goes along, and sends it only on a second touch.
  Future<void> _ask(Statistics statistics) async {
    final text = askAboutText(statistics);
    final isMoneyLeftOut =
        amountsHidden.value &&
        statistics.shown.any((item) => item.measure == Measure.spending);
    final goesOn = await showFinanceSheet<bool>(
      context,
      (context) => SheetBody(
        title: tr('Ask $assistantName', 'Tanya $assistantName'),
        button: MainButton(
          key: const Key('statistics_send'),
          label: tr('Send', 'Kirim'),
          onPressed: () => Navigator.of(context).pop(true),
        ),
        children: [
          Text(
            tr(
              'This message goes to your AI provider. It holds only these '
                  'numbers: no journal texts, no single nights or payments.',
              'Pesan ini dikirim ke penyedia AI Anda. Isinya hanya angka '
                  'berikut, tanpa isi jurnal, tanpa catatan tidur atau '
                  'transaksi satu per satu.',
            ),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          if (isMoneyLeftOut)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                tr(
                  'Spending is left out, as amounts are hidden.',
                  'Pengeluaran tidak ikut karena nominal disembunyikan.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          const SizedBox(height: 14),
          DecoratedBox(
            decoration: BoxDecoration(
              color: context.jarvis.bgSurfaceRaised,
              borderRadius: BorderRadius.circular(JarvisRadii.card),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                text,
                key: const Key('statistics_message'),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          ),
        ],
      ),
    );
    if ((goesOn ?? false) && mounted) {
      widget.onAsk(text);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_controller, amountsHidden]),
    builder: (context, _) {
      final statistics = _controller.statistics;
      final error = _controller.errorMessage;
      final canAsk =
          statistics != null &&
          statistics.shown.any(
            (item) => item.measure != Measure.spending || !amountsHidden.value,
          );
      return ListPage(
        title: tr('Statistics', 'Statistik'),
        button: canAsk
            ? MainButton(
                key: const Key('statistics_ask'),
                label: tr(
                  'Ask $assistantName about this',
                  'Tanya $assistantName soal ini',
                ),
                onPressed: () => _ask(statistics),
              )
            : null,
        children: [
          SegmentBar(
            segments: [
              for (final period in StatisticsPeriod.values)
                (
                  key: Key('statistics_${period.name}'),
                  label: periodLabel(period),
                ),
            ],
            selected: _controller.period.index,
            onSelect: (index) =>
                _controller.showPeriod(StatisticsPeriod.values[index]),
          ),
          if (error != null)
            NoticeCard(
              icon: LucideIcons.circleAlert,
              hue: JarvisHue.red,
              title: tr('Something went wrong', 'Ada yang gagal'),
              subtitle: error,
              action: tr('Try again', 'Coba lagi'),
              actionKey: const Key('statistics_retry'),
              onAction: _controller.load,
            )
          else if (statistics == null)
            const Padding(
              padding: EdgeInsets.all(28),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (statistics != null) ..._buildParts(context, statistics),
        ],
      );
    },
  );

  List<Widget> _buildParts(BuildContext context, Statistics statistics) {
    final textTheme = Theme.of(context).textTheme;
    if (statistics.start == null) {
      final semester = statistics.semester;
      return [
        Text(
          semester == null && !widget.showsClassHint
              ? tr('No semester has started.', 'Belum ada semester yang mulai.')
              : semester == null
              ? tr(
                  'No semester has started. Add one in the class schedule.',
                  'Belum ada semester yang mulai. Tambahkan di jadwal kelas.',
                )
              : tr(
                  '$semester has only just started. Come back tomorrow.',
                  '$semester baru mulai hari ini. Lihat lagi besok.',
                ),
          style: textTheme.bodyMedium,
        ),
      ];
    }
    final shown = statistics.shown;
    final waiting = statistics.waiting;
    final headline = shown.isEmpty ? null : describeComparison(shown.first);
    return [
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(describePeriod(statistics), style: textTheme.bodySmall),
          Semantics(
            header: true,
            child: Text(
              headline ??
                  (shown.isEmpty
                      ? tr(
                          'Not enough days to compare yet',
                          'Harinya belum cukup untuk dibandingkan',
                        )
                      : tr(
                          'No clear difference between your days',
                          'Belum ada beda yang jelas di antara hari Anda',
                        )),
              key: const Key('statistics_headline'),
              style: textTheme.headlineSmall?.copyWith(
                // Very large text would break the longer words.
                fontSize: MediaQuery.textScalerOf(context).scale(10) > 15
                    ? 18
                    : null,
              ),
            ),
          ),
          if (shown.isEmpty)
            Text(
              tr(
                'Record your sleep, mood, workouts, tasks and expenses as they '
                    'come. A comparison appears here once each side has '
                    '${countDays(statistics.leastDays)}.',
                'Catat tidur, suasana hati, olahraga, tugas, dan pengeluaran '
                    'seperti biasa. Perbandingan muncul di sini setelah tiap '
                    'sisi punya ${countDays(statistics.leastDays)}.',
              ),
              style: textTheme.bodyMedium,
            ),
        ],
      ),
      for (final (index, item) in shown.indexed)
        _ComparisonCard(
          item,
          currency: statistics.currency,
          // The headline has said it already.
          note: index == 0 && headline != null
              ? null
              : describeComparison(item) ??
                    tr('The difference is not clear', 'Bedanya belum jelas'),
        ),
      if (waiting.isNotEmpty)
        AppCard(
          isPlain: true,
          title: tr('Still missing days', 'Masih kurang hari'),
          children: [
            for (final item in waiting)
              _WaitingRow(item, leastDays: statistics.leastDays),
          ],
        ),
      if (shown.isNotEmpty)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Icon(
              LucideIcons.info,
              size: 18,
              color: context.jarvis.textSecondary,
            ),
            Expanded(
              child: Text(
                tr(
                  'Only patterns in what you recorded, and no proof of a '
                      'cause. Days without a record are left out. Computed '
                      'without AI.',
                  'Hanya pola dari catatan Anda, belum tentu sebab-akibat. '
                      'Hari tanpa catatan tidak dihitung. Dihitung tanpa AI.',
                ),
                style: textTheme.bodySmall,
              ),
            ),
          ],
        ),
    ];
  }
}

class _ComparisonCard extends StatelessWidget {
  const _ComparisonCard(this.item, {required this.currency, this.note});

  final Comparison item;
  final String currency;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final Comparison(:measure, :first, :second) = item;
    final look = measureLook(measure);
    final (firstName, secondName) = kindNames(item);
    final isShare = measure == Measure.mood || measure == Measure.habits;
    // A share is part of all days; the other bars are part of the longer one.
    final whole = isShare
        ? 100.0
        : math.max(first.value ?? 0, second.value ?? 0);
    final note = this.note;
    return AppCard(
      key: Key('statistics_${measure.name}_${item.split.name}'),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppRow(
              minHeight: 48,
              leading: Icon(
                look.icon,
                size: 21,
                color: look.hue.foreground(context),
              ),
              leadingGap: 10,
              title: look.title,
              titleStyle: const TextStyle(fontWeight: FontWeight.w600),
              subtitle: note,
            ),
            _buildKind(
              context,
              firstName,
              first,
              whole,
              look.hue.foreground(context),
            ),
            _buildKind(
              context,
              secondName,
              second,
              whole,
              context.jarvis.textSecondary,
            ),
            const SizedBox(height: 4),
          ],
        ),
      ],
    );
  }

  Widget _buildKind(
    BuildContext context,
    String name,
    KindOfDays kind,
    double whole,
    Color color,
  ) => MergeSemantics(
    child: MeterRow(
      title: name,
      value: Text(
        formatValue(item.measure, kind.value ?? 0, currency),
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      bar: QuietBar(
        part: whole == 0 ? 0 : (kind.value ?? 0) / whole,
        color: color,
        height: 12,
      ),
      detail: countDays(kind.days),
    ),
  );
}

/// How many days of each kind there are of those that are needed.
class _WaitingRow extends StatelessWidget {
  const _WaitingRow(this.item, {required this.leastDays});

  final Comparison item;
  final int leastDays;

  @override
  Widget build(BuildContext context) {
    final look = measureLook(item.measure);
    final (first, second) = kindNames(item);
    String count(String name, int days) => tr(
      '$name: ${math.min(days, leastDays)} of $leastDays',
      '$name: ${math.min(days, leastDays)} dari $leastDays',
    );
    final style = Theme.of(context).textTheme.bodySmall;
    return MergeSemantics(
      child: Padding(
        key: Key('statistics_wait_${item.measure.name}_${item.split.name}'),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 14,
          children: [
            Icon(look.icon, size: 21, color: look.hue.foreground(context)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    look.title,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  Text(count(first, item.first.days), style: style),
                  Text(count(second, item.second.days), style: style),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
