import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../auth/auth_controller.dart';

class JarvisShell extends StatefulWidget {
  const JarvisShell({super.key, this.authController});

  final AuthController? authController;

  @override
  State<JarvisShell> createState() => _JarvisShellState();
}

class _JarvisShellState extends State<JarvisShell> {
  int _selectedIndex = 0;

  static const _tabs = <_TabSpec>[
    _TabSpec(
      label: 'Home',
      title: 'JARVIS Command Center',
      subtitle: 'Today overview, pending approvals, and quick capture.',
      icon: Icons.home_outlined,
      selectedIcon: Icons.home,
    ),
    _TabSpec(
      label: 'Chat',
      title: 'JARVIS Chat',
      subtitle: 'Streaming assistant conversation with inline action cards.',
      icon: Icons.chat_bubble_outline,
      selectedIcon: Icons.chat_bubble,
    ),
    _TabSpec(
      label: 'Tasks',
      title: 'Tasks & Reminders',
      subtitle: 'Manage tasks, due dates, and synced local reminders.',
      icon: Icons.check_circle_outline,
      selectedIcon: Icons.check_circle,
    ),
    _TabSpec(
      label: 'Profile',
      title: 'Memory & Settings',
      subtitle: 'Personal memory, BYOK models, autonomy rules, and server URL.',
      icon: Icons.person_outline,
      selectedIcon: Icons.person,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final active = _tabs[_selectedIndex];
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final authController = widget.authController;

    return Scaffold(
      backgroundColor: tokens.bgCanvas,
      appBar: AppBar(
        backgroundColor: tokens.bgCanvas,
        foregroundColor: tokens.textPrimary,
        title: Text(active.title),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: JarvisSpacing.screenHorizontal,
            vertical: 24,
          ),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: tokens.bgSurface,
              borderRadius: BorderRadius.circular(JarvisRadii.card),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: tokens.brandAccentContainer,
                    borderRadius: BorderRadius.circular(JarvisRadii.card),
                  ),
                  child: Icon(
                    active.selectedIcon,
                    size: 28,
                    color: tokens.brandOnAccentContainer,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  active.title,
                  textAlign: TextAlign.center,
                  style: textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Text(
                  active.subtitle,
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
                if (_selectedIndex == 3 && authController != null) ...[
                  if (authController.currentUser != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      '${authController.currentUser!.username} · ${authController.currentUser!.email}',
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.textMuted,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const Key('profile_sign_out_button'),
                      onPressed: authController.logout,
                      style: OutlinedButton.styleFrom(
                        backgroundColor: tokens.semanticDangerSurface,
                        foregroundColor: tokens.semanticDanger,
                        side: BorderSide(color: tokens.semanticDangerBorder),
                        minimumSize: const Size(
                          0,
                          JarvisSpacing.minTouchTarget,
                        ),
                      ),
                      icon: const Icon(Icons.logout, size: 18),
                      label: const Text('Sign Out'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.bgNav,
          border: Border(top: BorderSide(color: tokens.borderSubtle)),
        ),
        child: NavigationBar(
          height: JarvisSpacing.navBarHeight,
          backgroundColor: tokens.bgNav,
          selectedIndex: _selectedIndex,
          onDestinationSelected: (index) {
            setState(() {
              _selectedIndex = index;
            });
          },
          destinations: [
            for (final tab in _tabs)
              NavigationDestination(
                icon: Icon(tab.icon),
                selectedIcon: Icon(tab.selectedIcon),
                label: tab.label,
              ),
          ],
        ),
      ),
    );
  }
}

class _TabSpec {
  const _TabSpec({
    required this.label,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selectedIcon,
  });

  final String label;
  final String title;
  final String subtitle;
  final IconData icon;
  final IconData selectedIcon;
}
