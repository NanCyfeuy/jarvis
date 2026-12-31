import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/device/quick_voice_device.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../profile/settings_page.dart';

/// Adds the buttons that open JARVIS to listen.
class QuickVoiceCard extends StatelessWidget {
  const QuickVoiceCard({super.key, this.device = const QuickVoiceDevice()});

  final QuickVoiceDevice device;

  @override
  Widget build(BuildContext context) {
    Widget row(
      String key,
      IconData icon,
      String label,
      Future<String?> Function() add,
    ) => ValueRow(
      key: Key(key),
      icon: icon,
      label: label,
      onTap: () async {
        final messenger = ScaffoldMessenger.of(context);
        final message = await add();
        if (message != null) {
          messenger
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(message)));
        }
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          children: [
            row(
              'quick_voice_add_home',
              LucideIcons.layoutGrid,
              tr('Add to home screen', 'Tambah ke layar utama'),
              () async => await device.addToHomeScreen()
                  ? null
                  : tr(
                      'Hold the JARVIS icon on your home screen, then drag '
                          'Quick voice out.',
                      'Tahan ikon JARVIS di layar utama, lalu seret Suara '
                          'cepat ke luar.',
                    ),
            ),
            row(
              'quick_voice_add_tile',
              LucideIcons.slidersHorizontal,
              tr('Add to quick settings', 'Tambah ke setelan cepat'),
              () async => switch (await device.addToQuickSettings()) {
                TileAnswer.added => tr(
                  'Quick voice is in the quick settings now.',
                  'Suara cepat sekarang ada di setelan cepat.',
                ),
                TileAnswer.present => tr(
                  'Quick voice is already there. Swipe down twice from the '
                      'top and look through the pages.',
                  'Suara cepat sudah ada di sana. Usap dua kali dari atas '
                      'layar, lalu cari di halaman berikutnya.',
                ),
                TileAnswer.declined => null,
                TileAnswer.manual => tr(
                  'Edit the quick settings of your phone and add Quick voice.',
                  'Ubah setelan cepat HP Anda, lalu tambahkan Suara cepat.',
                ),
              },
            ),
          ],
        ),
        const SizedBox(height: JarvisSpacing.sectionGap),
        SettingsNote(
          tr(
            'One tap outside the app, then say what $assistantName should do.',
            'Satu sentuhan dari luar aplikasi, lalu ucapkan apa yang harus '
                'dikerjakan $assistantName.',
          ),
        ),
      ],
    );
  }
}
