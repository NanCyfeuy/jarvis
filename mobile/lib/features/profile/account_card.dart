import 'package:flutter/material.dart';

import '../../core/theme.dart';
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
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final labelStyle = textTheme.bodySmall?.copyWith(color: tokens.textMuted);
    final buttonStyle = OutlinedButton.styleFrom(
      foregroundColor: tokens.textPrimary,
      side: BorderSide(color: tokens.borderStrong),
      minimumSize: const Size(double.infinity, JarvisSpacing.minTouchTarget),
      padding: const EdgeInsets.symmetric(horizontal: 12),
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
          Text('Account', style: textTheme.titleMedium),
          const SizedBox(height: JarvisSpacing.buttonGap),
          Text(onDevice ? 'Name' : 'Username', style: labelStyle),
          Text(user.username, style: textTheme.bodyLarge),
          if (!onDevice) ...[
            const SizedBox(height: JarvisSpacing.buttonGap),
            Text('Email', style: labelStyle),
            Text(user.email, style: textTheme.bodyLarge),
          ],
          const SizedBox(height: JarvisSpacing.sectionGap),
          OutlinedButton(
            key: const Key('profile_account_edit'),
            onPressed: () => showProfileSheet(
              context,
              (_) => AccountEditSheet(authController: authController),
            ),
            style: buttonStyle,
            child: Text(onDevice ? 'Edit Name' : 'Edit Account'),
          ),
          if (!onDevice) ...[
            const SizedBox(height: JarvisSpacing.buttonGap),
            OutlinedButton(
              key: const Key('profile_password_change'),
              onPressed: () => showProfileSheet(
                context,
                (_) => PasswordChangeSheet(authController: authController),
              ),
              style: buttonStyle,
              child: const Text('Change Password'),
            ),
          ],
        ],
      ),
    );
  }
}
