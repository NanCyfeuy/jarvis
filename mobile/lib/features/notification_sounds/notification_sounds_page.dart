import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/notifications/notification_sounds.dart';
import '../../core/notifications/sound_settings.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../profile/settings_page.dart';

extension on SoundGroup {
  String get label => switch (this) {
    SoundGroup.tasks => tr('Tasks and reminders', 'Tugas dan pengingat'),
    SoundGroup.habits => tr('Habits and workouts', 'Kebiasaan dan olahraga'),
    SoundGroup.rest => tr('Training timer', 'Timer latihan'),
    SoundGroup.classes => tr('Classes', 'Kelas'),
    SoundGroup.focus => tr('Focus', 'Fokus'),
    SoundGroup.money => tr('Money', 'Uang'),
    SoundGroup.summary => tr('Summaries', 'Ringkasan'),
  };

  /// What else rings with this sound.
  String? get details => switch (this) {
    SoundGroup.tasks => tr(
      'Also notes and flash cards',
      'Juga catatan dan kartu hafalan',
    ),
    SoundGroup.rest => tr(
      'End of a rest or hold',
      'Istirahat atau gerakan selesai',
    ),
    SoundGroup.money => tr('Debts and subscriptions', 'Utang dan langganan'),
    SoundGroup.summary => tr(
      'Of the day and the week, and routines',
      'Harian, mingguan, dan rutinitas',
    ),
    _ => null,
  };

  IconData get icon => switch (this) {
    SoundGroup.tasks => LucideIcons.listChecks,
    SoundGroup.habits => LucideIcons.repeat,
    SoundGroup.rest => LucideIcons.dumbbell,
    SoundGroup.classes => LucideIcons.graduationCap,
    SoundGroup.focus => LucideIcons.timer,
    SoundGroup.money => LucideIcons.wallet,
    SoundGroup.summary => LucideIcons.calendarCheck,
  };
}

String _stateName(ChannelState state) => switch (state) {
  ChannelState.usual => '',
  ChannelState.silent => tr('Silent', 'Senyap'),
  ChannelState.off => tr('Off', 'Mati'),
  ChannelState.otherSound => tr('Other sound', 'Suara lain'),
};

/// Builds a page from the sounds and from what the phone says about them, which
/// the user can change outside the app.
class _SoundsBuilder extends StatefulWidget {
  const _SoundsBuilder({required this.settings, required this.builder});

  final SoundSettings settings;
  final Widget Function(
    BuildContext context,
    Map<AlertChannel, ChannelState> states,
  )
  builder;

  @override
  State<_SoundsBuilder> createState() => _SoundsBuilderState();
}

class _SoundsBuilderState extends State<_SoundsBuilder> {
  late final AppLifecycleListener _lifecycle;
  Map<AlertChannel, ChannelState> _states = const {};

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _read);
    notificationSounds.addListener(_read);
    _read();
  }

  Future<void> _read() async {
    final states = await widget.settings.readStates();
    if (mounted) {
      setState(() => _states = states);
    }
  }

  @override
  void dispose() {
    notificationSounds.removeListener(_read);
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _states);
}

/// The sound of each kind of notification.
class NotificationSoundsPage extends StatefulWidget {
  const NotificationSoundsPage({super.key, required this.settings});

  final SoundSettings settings;

  @override
  State<NotificationSoundsPage> createState() => _NotificationSoundsPageState();
}

class _NotificationSoundsPageState extends State<NotificationSoundsPage> {
  @override
  void initState() {
    super.initState();
    // A sound can disappear while the app is open.
    widget.settings.repair();
  }

  @override
  Widget build(BuildContext context) => _SoundsBuilder(
    settings: widget.settings,
    builder: (context, states) => SubPage(
      title: tr('Notification sounds', 'Suara notifikasi'),
      children: [
        AppCard(
          children: [
            for (final group in SoundGroup.values) _row(context, group, states),
          ],
        ),
        SettingsNote(
          tr(
            'Volume and silent mode follow the phone. These choices are for '
                'this phone only and are not in the backup.',
            'Volume dan mode senyap mengikuti HP. Pilihan ini hanya untuk HP '
                'ini dan tidak ikut cadangan.',
          ),
        ),
      ],
    ),
  );

  Widget _row(
    BuildContext context,
    SoundGroup group,
    Map<AlertChannel, ChannelState> states,
  ) {
    final choice = soundOf(group);
    final textTheme = Theme.of(context).textTheme;
    final details = group.details;
    final channels = AlertChannel.of(group);
    final problems = [
      if (choice.isMissing)
        tr(
          'The chosen sound is gone. The default rings.',
          'Nada pilihan sudah tidak ada. Yang berbunyi bawaan HP.',
        ),
      for (final channel in channels)
        if (states[channel] case final state? when state != ChannelState.usual)
          tr(
            '${channels.length > 1 ? '${channel.label}: ' : ''}'
                '${_stateName(state).toLowerCase()} in the phone settings',
            '${channels.length > 1 ? '${channel.label}: ' : ''}'
                '${_stateName(state).toLowerCase()} di pengaturan HP',
          ),
    ];
    return AppRow(
      key: Key('sounds_${group.name}'),
      leading: Icon(group.icon, size: 22, color: context.jarvis.textPrimary),
      title: group.label,
      // Below the name, because both can be long.
      subtitleWidget: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (details != null) Text(details, style: textTheme.bodySmall),
          Text(
            choice.played.label,
            style: textTheme.bodySmall?.copyWith(
              color: context.jarvis.brandAccent,
            ),
          ),
          for (final problem in problems)
            Text(
              problem,
              style: textTheme.bodySmall?.copyWith(
                color: context.jarvis.semanticWarning,
              ),
            ),
        ],
      ),
      keepsTrailing: true,
      trailing: Icon(
        LucideIcons.chevronRight,
        size: 18,
        color: context.jarvis.textSecondary,
      ),
      onTap: () => openSettingsPage(
        context,
        SoundChoicePage(settings: widget.settings, group: group),
      ),
    );
  }
}

/// Lets the user hear and choose the sound of [group].
class SoundChoicePage extends StatefulWidget {
  const SoundChoicePage({
    super.key,
    required this.settings,
    required this.group,
  });

  final SoundSettings settings;
  final SoundGroup group;

  @override
  State<SoundChoicePage> createState() => _SoundChoicePageState();
}

class _SoundChoicePageState extends State<SoundChoicePage> {
  bool _isSaving = false;

  @override
  void dispose() {
    widget.settings.device.stop();
    super.dispose();
  }

  void _say(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _choose(NotificationSound sound) async {
    if (_isSaving) {
      return;
    }
    setState(() => _isSaving = true);
    final isChanged = await widget.settings.choose(widget.group, sound);
    if (mounted) {
      setState(() => _isSaving = false);
    }
    if (!isChanged) {
      _say(tr('The sound was not changed.', 'Suara belum berubah.'));
    }
  }

  Future<void> _pick() async {
    final device = widget.settings.device;
    final NotificationSound? sound;
    try {
      sound = await device.pick(soundOf(widget.group).sound);
    } on PlatformException {
      _say(
        tr(
          'This phone does not show its sounds here. Use its own page below.',
          'HP ini tidak menampilkan nadanya di sini. Pakai halaman HP di bawah.',
        ),
      );
      return;
    }
    if (sound == null) {
      return;
    }
    if (await device.isPlayable(sound.uri!) != true) {
      _say(
        tr(
          'The phone does not let $assistantName use this sound. Choose another one, '
              'or set it on the page of the phone below.',
          'HP tidak mengizinkan $assistantName memakai nada ini. Pilih yang lain, atau '
              'atur di halaman HP di bawah.',
        ),
      );
      return;
    }
    await _choose(sound);
  }

  Widget _check(bool isSelected) => isSelected
      ? Icon(LucideIcons.check, size: 20, color: context.jarvis.brandAccent)
      : const SizedBox(width: 20);

  Widget _option(NotificationSound sound, NotificationSound selected) =>
      Semantics(
        selected: sound == selected,
        child: AppRow(
          key: Key('sound_${sound.key}'),
          padding: const EdgeInsets.fromLTRB(4, 4, 16, 4),
          leadingGap: 4,
          leading: sound.isAudible
              ? IconButton(
                  key: Key('play_${sound.key}'),
                  tooltip: '${tr('Hear', 'Dengarkan')} ${sound.label}',
                  icon: const Icon(LucideIcons.play, size: 20),
                  onPressed: () => widget.settings.device.play(sound),
                )
              : const _LeadingIcon(LucideIcons.vibrate),
          title: sound.label,
          keepsTrailing: true,
          trailing: _check(sound == selected),
          onTap: () => _choose(sound),
        ),
      );

  @override
  Widget build(BuildContext context) => _SoundsBuilder(
    settings: widget.settings,
    builder: (context, states) {
      final group = widget.group;
      final choice = soundOf(group);
      final selected = choice.sound;
      final isOfPhone = selected.uri != null;
      final sharesChannel =
          group == SoundGroup.money &&
          choice.channelId(AlertChannel.money) == AlertChannel.reminders.id;
      return SubPage(
        title: group.label,
        children: [
          if (choice.isMissing)
            NoticeCard(
              icon: LucideIcons.triangleAlert,
              hue: JarvisHue.orange,
              title: tr(
                'The chosen sound is gone',
                'Nada pilihan sudah tidak ada',
              ),
              subtitle: tr(
                'The default of the phone rings instead.',
                'Yang berbunyi sekarang bawaan HP.',
              ),
            ),
          AppCard(
            title: tr('Sound', 'Suara'),
            children: [
              _option(NotificationSound.standard, selected),
              for (final sound in NotificationSound.own)
                _option(sound, selected),
              Semantics(
                selected: isOfPhone,
                child: AppRow(
                  key: const Key('sound_phone'),
                  padding: const EdgeInsets.fromLTRB(4, 4, 16, 4),
                  leadingGap: 4,
                  leading: const _LeadingIcon(LucideIcons.music),
                  title: tr('Choose from the phone', 'Pilih dari HP'),
                  subtitle: isOfPhone ? selected.label : null,
                  keepsTrailing: true,
                  trailing: isOfPhone
                      ? _check(true)
                      : Icon(
                          LucideIcons.chevronRight,
                          size: 18,
                          color: context.jarvis.textSecondary,
                        ),
                  onTap: _isSaving ? null : _pick,
                ),
              ),
              _option(NotificationSound.vibration, selected),
            ],
          ),
          AppCard(
            title: tr('On the phone', 'Di pengaturan HP'),
            children: [
              for (final channel in AlertChannel.of(group))
                ValueRow(
                  key: Key('channel_${channel.name}'),
                  label: channel.label,
                  value: _stateName(states[channel] ?? ChannelState.usual),
                  valueColor: context.jarvis.semanticWarning,
                  onTap: () => widget.settings.openOnPhone(channel),
                ),
            ],
          ),
          SettingsNote(
            [
              tr(
                'Volume and silent mode follow the phone. What you turn off '
                    'on its page stays off with every sound.',
                'Volume dan mode senyap mengikuti HP. Yang Anda matikan di '
                    'halaman HP tetap mati, apa pun suaranya.',
              ),
              if (sharesChannel)
                tr(
                  'With the default, the phone shows this together with '
                      'Reminders.',
                  'Dengan suara bawaan, HP menampilkannya bersama Pengingat.',
                ),
            ].join(' '),
          ),
        ],
      );
    },
  );
}

/// As wide as the button of the other rows.
class _LeadingIcon extends StatelessWidget {
  const _LeadingIcon(this.icon);

  final IconData icon;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 48,
    height: 48,
    child: Icon(icon, size: 20, color: context.jarvis.textPrimary),
  );
}
