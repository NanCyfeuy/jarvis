import 'package:flutter/material.dart';

import '../../core/notifications/reminder_notification_service.dart';
import '../../core/theme.dart';
import '../auth/auth_controller.dart';
import '../chat/chat_controller.dart';
import '../chat/chat_screen.dart';
import '../home/home_controller.dart';
import '../home/home_screen.dart';
import '../tasks/tasks_controller.dart';
import '../tasks/tasks_screen.dart';

class JarvisShell extends StatefulWidget {
  const JarvisShell({
    super.key,
    this.authController,
    this.notificationScheduler,
  });

  final AuthController? authController;
  final ReminderNotificationScheduler? notificationScheduler;

  @override
  State<JarvisShell> createState() => _JarvisShellState();
}

class _JarvisShellState extends State<JarvisShell> {
  int _selectedIndex = 0;
  HomeController? _homeController;
  ChatController? _chatController;
  TasksController? _tasksController;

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
  void initState() {
    super.initState();
    _initTabControllers();
  }

  void _initTabControllers() {
    final auth = widget.authController;
    if (auth == null) {
      _homeController = null;
      _chatController = null;
      _tasksController = null;
      return;
    }
    final home = HomeController(apiClient: auth.apiClient);
    final tasks = TasksController(
      apiClient: auth.apiClient,
      notificationScheduler: widget.notificationScheduler,
      onWorkspaceMutated: () => home.load(),
    );
    final chat = ChatController(
      apiClient: auth.apiClient,
      onWorkspaceMutated: () {
        home.load();
        tasks.load();
      },
    );
    _homeController = home;
    _chatController = chat;
    _tasksController = tasks;
  }

  void _disposeTabControllers() {
    _homeController?.dispose();
    _chatController?.dispose();
    _tasksController?.dispose();
    _homeController = null;
    _chatController = null;
    _tasksController = null;
  }

  @override
  void didUpdateWidget(covariant JarvisShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.authController != widget.authController ||
        oldWidget.notificationScheduler != widget.notificationScheduler) {
      _disposeTabControllers();
      _initTabControllers();
    }
  }

  @override
  void dispose() {
    _disposeTabControllers();
    super.dispose();
  }

  void _handleQuickChatSubmit(String prompt) {
    setState(() {
      _selectedIndex = 1;
    });
    _chatController?.sendMessage(prompt);
  }

  void _openAiSettings() {
    setState(() {
      _selectedIndex = 3;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final authController = widget.authController;

    final tabViews = <Widget>[
      if (_homeController != null)
        HomeScreen(
          controller: _homeController!,
          onQuickChatSubmit: _handleQuickChatSubmit,
        )
      else
        _PlaceholderTabView(spec: _tabs[0]),
      if (_chatController != null)
        ChatScreen(
          controller: _chatController!,
          onOpenAiSettings: _openAiSettings,
        )
      else
        _PlaceholderTabView(spec: _tabs[1]),
      if (_tasksController != null)
        TasksScreen(controller: _tasksController!)
      else
        _PlaceholderTabView(spec: _tabs[2]),
      _PlaceholderTabView(
        spec: _tabs[3],
        authController: authController,
        showSignOut: true,
      ),
    ];

    return Scaffold(
      backgroundColor: tokens.bgCanvas,
      body: IndexedStack(index: _selectedIndex, children: tabViews),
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

class _PlaceholderTabView extends StatelessWidget {
  const _PlaceholderTabView({
    required this.spec,
    this.authController,
    this.showSignOut = false,
  });

  final _TabSpec spec;
  final AuthController? authController;
  final bool showSignOut;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              JarvisSpacing.topBarHorizontal,
              16,
              JarvisSpacing.topBarHorizontal,
              8,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(spec.title, style: textTheme.titleLarge),
            ),
          ),
          Expanded(
            child: Center(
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
                          spec.selectedIcon,
                          size: 28,
                          color: tokens.brandOnAccentContainer,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        spec.title,
                        textAlign: TextAlign.center,
                        style: textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        spec.subtitle,
                        textAlign: TextAlign.center,
                        style: textTheme.bodyMedium?.copyWith(
                          color: tokens.textSecondary,
                        ),
                      ),
                      if (showSignOut && authController != null) ...[
                        if (authController!.currentUser != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            '${authController!.currentUser!.username} · ${authController!.currentUser!.email}',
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
                            onPressed: authController!.logout,
                            style: OutlinedButton.styleFrom(
                              backgroundColor: tokens.semanticDangerSurface,
                              foregroundColor: tokens.semanticDanger,
                              side: BorderSide(
                                color: tokens.semanticDangerBorder,
                              ),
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
