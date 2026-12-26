import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/device/quick_voice_device.dart';
import '../../core/theme.dart';

/// Adds the buttons that open JARVIS to listen.
class QuickVoiceCard extends StatelessWidget {
  const QuickVoiceCard({super.key, this.device = const QuickVoiceDevice()});

  final QuickVoiceDevice device;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    Widget button(
      String key,
      String label,
      Future<bool> Function() add,
      String help,
    ) => OutlinedButton(
      key: Key(key),
      onPressed: () async {
        final messenger = ScaffoldMessenger.of(context);
        if (!await add()) {
          messenger.showSnackBar(SnackBar(content: Text(help)));
        }
      },
      style: OutlinedButton.styleFrom(
        foregroundColor: tokens.textPrimary,
        side: BorderSide(color: tokens.borderStrong),
        minimumSize: const Size(double.infinity, JarvisSpacing.minTouchTarget),
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
      child: Text(label),
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Quick Voice', 'Suara cepat'), style: textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            tr('One tap outside the app, then say what JARVIS should do.', 'Satu sentuhan dari luar aplikasi, lalu ucapkan apa yang harus dikerjakan JARVIS.'),
            style: textTheme.bodySmall?.copyWith(color: tokens.textSecondary),
          ),
          const SizedBox(height: JarvisSpacing.sectionGap),
          button(
            'quick_voice_add_home',
            tr('Add to Home Screen', 'Tambah ke layar utama'),
            device.addToHomeScreen,
            tr('Hold the JARVIS icon on your home screen, then drag Quick voice out.', 'Tahan ikon JARVIS di layar utama, lalu seret Suara cepat ke luar.'),
          ),
          const SizedBox(height: JarvisSpacing.buttonGap),
          button(
            'quick_voice_add_tile',
            tr('Add to Quick Settings', 'Tambah ke setelan cepat'),
            device.addToQuickSettings,
            tr('Edit the quick settings of your phone and add Quick voice.', 'Ubah setelan cepat HP Anda, lalu tambahkan Suara cepat.'),
          ),
        ],
      ),
    );
  }
}
