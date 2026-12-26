import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/class_item.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'class_form_screen.dart';
import 'class_labels.dart';
import 'classes_controller.dart';

Future<void> openClasses(BuildContext context, ClassesController controller) =>
    _open(context, ClassesScreen(controller: controller));

/// Opens the form of [item], or an empty one.
Future<void> openClassForm(
  BuildContext context,
  ClassesController controller, [
  ClassItem? item,
]) => _open(context, ClassFormScreen(controller: controller, item: item));

Future<void> _open(BuildContext context, Widget screen) {
  // The keyboard would open again when the user comes back.
  FocusManager.instance.primaryFocus?.unfocus();
  return Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => screen));
}

/// The classes of the week, by day.
class ClassesScreen extends StatelessWidget {
  const ClassesScreen({super.key, required this.controller});

  final ClassesController controller;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: SubPageBar(title: tr('Class schedule', 'Jadwal kuliah')),
      floatingActionButton: FloatingActionButton(
        key: const Key('classes_add'),
        heroTag: null,
        tooltip: tr('New class', 'Kuliah baru'),
        onPressed: () => openClassForm(context, controller),
        child: const Icon(LucideIcons.plus),
      ),
      body: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => RefreshIndicator(
            onRefresh: controller.load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              children: [
                for (final card in _buildCards(context))
                  Padding(
                    padding: const EdgeInsets.only(
                      bottom: JarvisSpacing.sectionGap,
                    ),
                    child: card,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildCards(BuildContext context) {
    final error = controller.errorMessage;
    final current = controller.current;
    final today = controller.today;
    final ended = [
      for (final item in controller.classes)
        if (item.isEnded(today)) item,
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
            'JARVIS may not show notifications',
            'JARVIS belum boleh menampilkan notifikasi',
          ),
          action: tr('Turn on', 'Nyalakan'),
          onAction: controller.allowReminders,
        ),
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
          ],
        ),
      for (var weekday = 1; weekday <= 7; weekday++)
        if (current.any((item) => item.weekday == weekday))
          AppCard(
            key: Key('classes_day_$weekday'),
            title: weekdayName(weekday),
            trailing: weekday == today.weekday
                ? Text(
                    tr('Today', 'Hari ini'),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: context.jarvis.brandAccent,
                    ),
                  )
                : null,
            dividerIndent: 50,
            children: [
              for (final item in current)
                if (item.weekday == weekday)
                  ClassRow(
                    key: Key('class_${item.id}'),
                    item: item,
                    onTap: () => openClassForm(context, controller, item),
                  ),
            ],
          ),
      if (ended.isNotEmpty)
        AppCard(
          key: const Key('classes_ended'),
          title: tr('Ended', 'Sudah berakhir'),
          dividerIndent: 50,
          children: [
            for (final item in ended)
              ClassRow(
                key: Key('class_${item.id}'),
                item: item,
                isOver: true,
                subtitle:
                    '${weekdayName(item.weekday)}, '
                    '${tr('until', 'sampai')} '
                    '${formatShortDay(item.until!, now: today)}',
                onTap: () => openClassForm(context, controller, item),
              ),
          ],
        ),
    ];
  }
}
