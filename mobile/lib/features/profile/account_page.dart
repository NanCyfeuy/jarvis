import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/network/server_address.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../auth/auth_controller.dart';
import 'account_card.dart';
import 'settings_page.dart';

/// Who uses the app, and where the data is kept.
class AccountPage extends StatelessWidget {
  const AccountPage({super.key, required this.authController});

  final AuthController authController;

  Future<void> _confirmUseServer(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Connect to a server?', 'Hubungkan ke server?')),
        content: Text(
          tr(
            'The data on this phone stays here but is not copied to the '
                'server. Its reminders stop until you use this phone again.',
            'Data di HP ini tetap ada tetapi tidak disalin ke server. '
                'Pengingatnya berhenti sampai Anda memakai HP ini lagi.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Cancel', 'Batal')),
          ),
          TextButton(
            key: const Key('confirm_use_server_button'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('Continue', 'Lanjut')),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await authController.useRemoteServer();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: authController,
    builder: (context, _) {
      final auth = authController;
      final serverUrl = auth.serverUrl;
      return SubPage(
        title: tr('Account', 'Akun'),
        children: [
          AccountCard(authController: auth),
          if (auth.isOnDevice) ...[
            AppCard(
              children: [
                ValueRow(
                  key: const Key('profile_use_server_button'),
                  label: tr('Connect to a server', 'Hubungkan ke server'),
                  onTap: () => _confirmUseServer(context),
                ),
              ],
            ),
            SettingsNote(
              tr(
                'For a JARVIS server that you run yourself.',
                'Untuk server JARVIS yang Anda jalankan sendiri.',
              ),
            ),
          ] else ...[
            if (serverUrl != null && serverUrl.isNotEmpty)
              SettingsNote('Server: $serverUrl'),
            if (isExposedServer(serverUrl ?? ''))
              SettingsNote(
                key: const Key('profile_exposed_server_warning'),
                tr(
                  'This address has no encryption. Over the internet, others '
                      'can read your data on the way. Sign out and use an '
                      'address with https://.',
                  'Alamat ini tanpa enkripsi. Lewat internet, orang lain bisa '
                      'membaca data Anda di jalan. Keluar, lalu pakai alamat '
                      'dengan https://.',
                ),
              ),
            OutlinedButton(
              key: const Key('profile_sign_out_button'),
              onPressed: auth.isSigningOut ? null : auth.logout,
              style: OutlinedButton.styleFrom(
                foregroundColor: context.jarvis.semanticDanger,
                minimumSize: const Size.fromHeight(JarvisSpacing.minTouchTarget),
              ),
              child: Text(
                auth.isSigningOut
                    ? tr('Signing out...', 'Keluar...')
                    : tr('Sign out', 'Keluar'),
              ),
            ),
          ],
        ],
      );
    },
  );
}
