import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../shared/widgets/app_ui.dart';
import '../auth/auth_controller.dart';
import 'account_edit_sheet.dart';
import 'password_change_sheet.dart';
import 'profile_sheet.dart';

/// Username and email of the signed-in user, with the actions to change them.
class AccountCard extends StatelessWidget {
  const AccountCard({super.key, required this.authController});

  final AuthController authController;

  @override
  Widget build(BuildContext context) {
    final user = authController.currentUser;
    if (user == null) {
      return const SizedBox.shrink();
    }
    final onDevice = authController.isOnDevice;
    return AppCard(
      children: [
        ValueRow(
          key: const Key('profile_account_edit'),
          label: tr('Name', 'Nama'),
          value: user.username,
          onTap: () => showProfileSheet(
            context,
            (_) => AccountEditSheet(authController: authController),
          ),
        ),
        if (!onDevice) ...[
          ValueRow(label: 'Email', value: user.email),
          ValueRow(
            key: const Key('profile_password_change'),
            label: tr('Change password', 'Ganti kata sandi'),
            onTap: () => showProfileSheet(
              context,
              (_) => PasswordChangeSheet(authController: authController),
            ),
          ),
        ],
      ],
    );
  }
}
