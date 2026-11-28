import 'package:flutter/material.dart';

class JarvisShell extends StatefulWidget {
  const JarvisShell({super.key});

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
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: Text(active.title)),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                active.selectedIcon,
                size: 48,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 16),
              Text(active.title, style: textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(
                active.subtitle,
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium,
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: NavigationBar(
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
