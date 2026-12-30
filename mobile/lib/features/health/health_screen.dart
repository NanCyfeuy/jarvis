import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/health_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/bar_columns.dart';
import '../../shared/widgets/failure_card.dart';
import '../../shared/widgets/option_sheet.dart';
import '../finance/finance_ui.dart' show QuietBar, showFinanceSheet;
import 'health_controller.dart';
import 'health_labels.dart';
import 'health_sheets.dart';

/// More glasses than these do not fit side by side.
const _maxBlocks = 12;

/// Sleep, water and weight. Each part stands alone.
class HealthScreen extends StatefulWidget {
  const HealthScreen({super.key, required this.controller});

  final HealthController controller;

  @override
  State<HealthScreen> createState() => _HealthScreenState();
}

class _HealthScreenState extends State<HealthScreen> {
  HealthController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    // Not while the page is built.
    Future.microtask(_controller.load);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final log = _controller.data;
      final error = _controller.loadError;
      return SubPage(
        title: tr('Health', 'Kesehatan'),
        children: [
          if (error != null)
            FailureCard(
              title: tr(
                'Your health log could not be loaded',
                'Catatan kesehatan gagal dimuat',
              ),
              message: error,
              retryKey: const Key('health_retry'),
              isRetrying: _controller.isLoading,
              onRetry: _controller.load,
            ),
          if (log == null && error == null)
            const Padding(
              padding: EdgeInsets.all(48),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (log != null) ...[
            _SleepCard(controller: _controller, log: log),
            _WaterCard(controller: _controller, log: log),
            _WeightCard(controller: _controller, log: log),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 8,
              children: [
                Icon(
                  LucideIcons.mic,
                  size: 17,
                  color: context.jarvis.textSecondary,
                ),
                Flexible(
                  child: Text(
                    tr(
                      'You can also say: “I drank two glasses”',
                      'Bisa juga: “$assistantName, saya minum dua gelas”',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ],
        ],
      );
    },
  );
}

/// One part with its name, what stands beside it, and a button below.
class _PartCard extends StatelessWidget {
  const _PartCard({
    required this.headKey,
    required this.icon,
    required this.hue,
    required this.title,
    required this.value,
    required this.onOpen,
    required this.children,
  });

  final Key headKey;
  final IconData icon;
  final JarvisHue hue;
  final String title;
  final String value;
  final VoidCallback onOpen;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => AppCard(
    children: [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppRow(
            key: headKey,
            minHeight: 48,
            leading: Icon(icon, size: 21, color: hue.foreground(context)),
            leadingGap: 10,
            title: title,
            titleStyle: const TextStyle(fontWeight: FontWeight.w600),
            onTap: onOpen,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                Flexible(child: MutedText(value)),
                Icon(
                  LucideIcons.chevronRight,
                  size: 18,
                  color: context.jarvis.textSecondary,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ],
      ),
    ],
  );
}

class _BigNumber extends StatelessWidget {
  const _BigNumber(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: AlignmentDirectional.centerStart,
    child: Text(
      text,
      style: Theme.of(context).textTheme.headlineMedium?.copyWith(
        fontWeight: FontWeight.w700,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
  );
}

class _PartButton extends StatelessWidget {
  const _PartButton({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
      child: Text(label, textAlign: TextAlign.center),
    ),
  );
}

class _SleepCard extends StatelessWidget {
  const _SleepCard({required this.controller, required this.log});

  final HealthController controller;
  final HealthLog log;

  @override
  Widget build(BuildContext context) {
    final today = controller.today;
    final last = log.sleep.firstOrNull;
    final isToday = last != null && last.day == today;
    final nights = {for (final night in log.sleep) night.day: night.minutes};
    final days = [
      for (var back = 6; back >= 0; back--)
        DateTime(today.year, today.month, today.day - back),
    ];
    return _PartCard(
      headKey: const Key('health_sleep'),
      icon: LucideIcons.moon,
      hue: JarvisHue.violet,
      title: tr('Sleep', 'Tidur'),
      value: last == null
          ? ''
          : '${shownClock(last.start)} – ${shownClock(last.end)}',
      onOpen: () =>
          _open(context, _EntriesPage(controller: controller, isSleep: true)),
      children: [
        if (last == null)
          Text(
            tr(
              'Write down when you fell asleep and woke up.',
              'Catat jam tidur dan jam bangun Anda.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          )
        else ...[
          _BigNumber(formatLength(last.minutes)),
          if (!isToday)
            Text(
              formatDay(last.day, now: today),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          const SizedBox(height: 8),
          BarColumns(
            height: 64,
            color: JarvisHue.violet.foreground(context),
            format: (value) => formatLength(value.round()),
            bars: [
              for (final day in days)
                (
                  label: weekdayShort(day.weekday),
                  name: formatDay(day, now: today),
                  value: (nights[day] ?? 0).toDouble(),
                ),
            ],
          ),
        ],
        if (!isToday)
          _PartButton(
            key: const Key('health_add_sleep'),
            label: tr('Add last night', 'Catat tidur semalam'),
            onPressed: () => showFinanceSheet<void>(
              context,
              (_) => SleepSheet(controller: controller),
            ),
          ),
      ],
    );
  }
}

class _WaterCard extends StatelessWidget {
  const _WaterCard({required this.controller, required this.log});

  final HealthController controller;
  final HealthLog log;

  Future<void> _pickGoal(BuildContext context) async {
    final picked = await pickOption(context, {
      for (var glasses = 1; glasses <= 20; glasses++)
        glasses: formatGlasses(glasses),
    }, log.waterGoal);
    if (picked != null &&
        picked != log.waterGoal &&
        !await controller.saveWaterGoal(picked) &&
        context.mounted) {
      _say(context, controller.errorMessage);
    }
  }

  Future<void> _add(BuildContext context, int change) async {
    if (!await controller.addWater(change) && context.mounted) {
      _say(context, controller.errorMessage);
    }
  }

  @override
  Widget build(BuildContext context) {
    final glasses = controller.glasses;
    final goal = log.waterGoal;
    final color = JarvisHue.cyan.foreground(context);
    return _PartCard(
      headKey: const Key('health_water'),
      icon: LucideIcons.droplet,
      hue: JarvisHue.cyan,
      title: tr('Water', 'Air minum'),
      value: tr(
        '$glasses of ${formatGlasses(goal)}',
        '$glasses dari ${formatGlasses(goal)}',
      ),
      onOpen: () => _pickGoal(context),
      children: [
        ExcludeSemantics(
          child: goal > _maxBlocks
              ? QuietBar(part: glasses / goal, color: color)
              : Row(
                  spacing: 6,
                  children: [
                    for (var index = 0; index < goal; index++)
                      Expanded(
                        child: Container(
                          height: 38,
                          decoration: BoxDecoration(
                            color: index < glasses
                                ? color
                                : context.jarvis.bgSurfaceRaised,
                            borderRadius: BorderRadius.circular(9),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: 10,
          children: [
            Expanded(
              child: _PartButton(
                key: const Key('health_add_water'),
                label: tr('Add a glass', 'Tambah segelas'),
                onPressed: () => _add(context, 1),
              ),
            ),
            IconButton.outlined(
              key: const Key('health_less_water'),
              tooltip: tr('Take a glass off', 'Kurangi segelas'),
              onPressed: glasses == 0 ? null : () => _add(context, -1),
              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
              style: IconButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(JarvisRadii.button),
                ),
                side: BorderSide.none,
                backgroundColor: context.jarvis.bgSurfaceRaised,
              ),
              icon: const Icon(LucideIcons.minus, size: 20),
            ),
          ],
        ),
      ],
    );
  }
}

class _WeightCard extends StatelessWidget {
  const _WeightCard({required this.controller, required this.log});

  final HealthController controller;
  final HealthLog log;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final today = controller.today;
    final last = log.weights.firstOrNull;
    final change = log.change;
    final target = log.weightTarget;
    final recent = [
      for (final weight in log.weights.reversed)
        if (daysBetween(weight.day, today) <= 90) weight,
    ];
    return _PartCard(
      headKey: const Key('health_weight'),
      icon: LucideIcons.scale,
      hue: JarvisHue.green,
      title: tr('Weight', 'Berat badan'),
      value: target == null ? '' : 'Target ${formatKg(target)} kg',
      onOpen: () =>
          _open(context, _EntriesPage(controller: controller, isSleep: false)),
      children: [
        if (last == null)
          Text(
            tr(
              'Write your weight down when you want to follow it.',
              'Catat berat badan bila Anda ingin memantaunya.',
            ),
            style: textTheme.bodySmall,
          )
        else
          Row(
            spacing: 12,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _BigNumber('${formatKg(last.kg)} kg'),
                    Text(
                      change != null
                          ? describeChange(change, today)
                          : formatDay(last.day, now: today),
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (recent.length > 1)
                Expanded(
                  child: ExcludeSemantics(
                    child: SizedBox(
                      height: 72,
                      child: CustomPaint(
                        painter: _LinePainter(
                          weights: recent,
                          color: JarvisHue.green.foreground(context),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        _PartButton(
          key: const Key('health_add_weight'),
          label: tr('Add a weight', 'Catat berat'),
          onPressed: () => showFinanceSheet<void>(
            context,
            (_) => WeightSheet(controller: controller),
          ),
        ),
      ],
    );
  }
}

/// The weights over time, each at its day.
class _LinePainter extends CustomPainter {
  const _LinePainter({required this.weights, required this.color});

  final List<WeightEntry> weights;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 5.0;
    final values = [for (final weight in weights) weight.kg];
    final low = values.reduce(math.min);
    final high = values.reduce(math.max);
    // A small change does not look like a big one.
    final span = math.max(high - low, 2);
    final middle = (high + low) / 2;
    final length = math.max(
      daysBetween(weights.first.day, weights.last.day),
      1,
    );
    Offset at(WeightEntry weight) => Offset(
      inset +
          (size.width - 2 * inset) *
              daysBetween(weights.first.day, weight.day) /
              length,
      size.height / 2 - (size.height - 2 * inset) * (weight.kg - middle) / span,
    );
    final path = Path()..moveTo(at(weights.first).dx, at(weights.first).dy);
    for (final weight in weights.skip(1)) {
      path.lineTo(at(weight).dx, at(weight).dy);
    }
    canvas
      ..drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      )
      ..drawCircle(at(weights.last), 4, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_LinePainter oldDelegate) =>
      oldDelegate.weights != weights || oldDelegate.color != color;
}

void _open(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

void _say(BuildContext context, String? message) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            message ??
                tr(
                  'That did not work. Try again.',
                  'Belum berhasil. Coba lagi.',
                ),
          ),
        ),
      );

/// The nights or the weights that were written down, to change them.
class _EntriesPage extends StatelessWidget {
  const _EntriesPage({required this.controller, required this.isSleep});

  final HealthController controller;
  final bool isSleep;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final log = controller.data;
      final today = controller.today;
      final target = log?.weightTarget;
      void edit(Widget sheet) => showFinanceSheet<void>(context, (_) => sheet);
      final rows = <Widget>[
        if (isSleep)
          for (final night in log?.sleep ?? const <SleepEntry>[])
            AppRow(
              key: Key('sleep_${dateOnly(night.day)}'),
              title: formatDay(night.day, now: today),
              subtitle: '${shownClock(night.start)} – ${shownClock(night.end)}',
              trailing: MutedText(formatLength(night.minutes)),
              onTap: () =>
                  edit(SleepSheet(controller: controller, entry: night)),
            )
        else
          for (final weight in log?.weights ?? const <WeightEntry>[])
            AppRow(
              key: Key('weight_${dateOnly(weight.day)}'),
              title: formatDay(weight.day, now: today),
              trailing: MutedText('${formatKg(weight.kg)} kg'),
              onTap: () =>
                  edit(WeightSheet(controller: controller, entry: weight)),
            ),
      ];
      return SubPage(
        title: isSleep ? tr('Sleep', 'Tidur') : tr('Weight', 'Berat badan'),
        button: MainButton(
          key: const Key('health_add'),
          label: isSleep
              ? tr('Add a night', 'Catat tidur')
              : tr('Add a weight', 'Catat berat'),
          onPressed: () => edit(
            isSleep
                ? SleepSheet(controller: controller)
                : WeightSheet(controller: controller),
          ),
        ),
        children: [
          if (!isSleep)
            AppCard(
              children: [
                ValueRow(
                  key: const Key('health_target'),
                  icon: LucideIcons.flag,
                  label: tr('My target', 'Target saya'),
                  value: target == null
                      ? tr('None', 'Tidak ada')
                      : '${formatKg(target)} kg',
                  onTap: () => edit(WeightTargetSheet(controller: controller)),
                ),
              ],
            ),
          if (rows.isEmpty)
            Text(
              tr('Nothing written down yet.', 'Belum ada catatan.'),
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
            AppCard(children: rows),
        ],
      );
    },
  );
}
