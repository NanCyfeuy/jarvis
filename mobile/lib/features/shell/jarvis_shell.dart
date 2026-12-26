import 'package:flutter/material.dart';

import '../../core/models/domain_models.dart';
import '../../core/network/api_models.dart';
import '../../core/notifications/reminder_notification_service.dart';
import '../../core/theme.dart';
import '../../core/vision/vision_image_picker.dart';
import '../../core/voice/voice_service.dart';
import '../auth/auth_controller.dart';
import '../backup/backup_card.dart';
import '../calendar/calendar_week_screen.dart';
import '../chat/chat_controller.dart';
import '../chat/chat_screen.dart';
import '../finance/finance_controller.dart';
import '../finance/finance_shell.dart';
import '../home/home_controller.dart';
import '../home/home_screen.dart';
import '../profile/profile_controller.dart';
import '../profile/profile_screen.dart';
import '../quick_voice/quick_voice_controller.dart';
import '../tasks/reminder_form_sheet.dart';
import '../tasks/task_form_sheet.dart';
import '../tasks/tasks_controller.dart';
import '../tasks/tasks_format.dart';
import '../tasks/tasks_screen.dart';

class JarvisShell extends StatefulWidget {
  const JarvisShell({
    super.key,
    this.authController,
    this.notificationScheduler,
    this.voiceService,
    this.visionPicker,
    this.onQuickVoiceHost,
  });

  final AuthController? authController;
  final ReminderNotificationScheduler? notificationScheduler;
  final VoiceInteractionService? voiceService;
  final VisionImagePicker? visionPicker;

  /// Receives what answers spoken requests, and null when it goes away.
  final ValueChanged<QuickVoiceHost?>? onQuickVoiceHost;

  @override
  State<JarvisShell> createState() => _JarvisShellState();
}

class _JarvisShellState extends State<JarvisShell> {
  int _selectedIndex = 0;
  bool _profileAdvancedExpanded = false;
  HomeController? _homeController;
  ChatController? _chatController;
  TasksController? _tasksController;
  ProfileController? _profileController;
  Route<void>? _financeRoute;
  Route<void>? _calendarRoute;
  bool _editingCreated = false;
  String? _savedLanguage;

  // Position of the Finance entry in the main menu. It opens a route instead of
  // a tab, so menu positions after it are one higher than the tab index.
  static const _financeDestination = 3;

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
      _profileController = null;
      return;
    }
    late final HomeController home;
    late final TasksController tasks;
    home = HomeController(
      apiClient: auth.apiClient,
      onWorkspaceMutated: () => tasks.load(),
    );
    tasks = TasksController(
      apiClient: auth.apiClient,
      notificationScheduler:
          widget.notificationScheduler ?? auth.notificationScheduler,
      onWorkspaceMutated: () => home.load(),
    );
    final profile = ProfileController(
      apiClient: auth.apiClient,
      onWorkspaceMutated: () => home.load(),
    );
    final chat = ChatController(
      apiClient: auth.apiClient,
      voiceService: widget.voiceService,
      visionPicker: widget.visionPicker,
      preferredLanguageGetter: () => profile.preferences?.language ?? 'id',
      onWorkspaceMutated: () {
        home.load();
        tasks.load();
      },
    );
    _homeController = home;
    _chatController = chat;
    _tasksController = tasks;
    _profileController = profile;
    profile.addListener(_rememberLanguage);
    widget.onQuickVoiceHost?.call(
      QuickVoiceHost(
        chat: chat,
        saveTask: (text) async {
          final fits = text.length <= _maxTaskTitle;
          final task = await tasks.createTask(
            title: fits ? text : '${text.substring(0, _maxTaskTitle - 1)}…',
            description: fits ? null : text,
          );
          return task == null
              ? tasks.errorMessage ?? 'The task was not saved.'
              : null;
        },
        openChat: _openChat,
      ),
    );
  }

  static const _maxTaskTitle = 255;

  /// The next spoken request may come before the server has answered.
  void _rememberLanguage() {
    final language = _profileController?.preferences?.language;
    if (language == null || language == _savedLanguage) {
      return;
    }
    _savedLanguage = language;
    widget.authController?.apiClient.storage
        .writeLanguage(language)
        .ignore();
  }

  void _openChat() {
    _removeFinanceRoute();
    _removeCalendarRoute();
    setState(() => _selectedIndex = 1);
  }

  void _disposeTabControllers() {
    widget.onQuickVoiceHost?.call(null);
    _removeFinanceRoute();
    _removeCalendarRoute();
    _homeController?.dispose();
    _chatController?.dispose();
    _tasksController?.dispose();
    _profileController?.dispose();
    _homeController = null;
    _chatController = null;
    _tasksController = null;
    _profileController = null;
  }

  @override
  void didUpdateWidget(covariant JarvisShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.authController != widget.authController ||
        oldWidget.notificationScheduler != widget.notificationScheduler ||
        oldWidget.voiceService != widget.voiceService ||
        oldWidget.visionPicker != widget.visionPicker) {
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

  void _handleScanReceipt(VisionImageSource source) {
    setState(() {
      _selectedIndex = 1;
    });
    _chatController?.analyzePickedImage(source: source, mode: 'receipt');
  }

  /// Reloads Home together with the reminders, which updates the alarms.
  Future<void> _refreshHome() async {
    await Future.wait<void>([
      ?_homeController?.load(),
      ?_tasksController?.load(),
    ]);
  }

  void _openAiSettings() {
    setState(() {
      _selectedIndex = 3;
      _profileAdvancedExpanded = true;
    });
  }

  /// Opens the edit form for what an executed action created, filled with the
  /// newest version on the server.
  Future<void> _editCreated(String proposalId, CreatedItem item) async {
    final auth = widget.authController;
    final tasks = _tasksController;
    if (auth == null || tasks == null || _editingCreated) {
      return;
    }
    final scheduler =
        widget.notificationScheduler ?? auth.notificationScheduler;
    final epoch = scheduler.lifecycleEpoch;
    final phase = auth.phase;
    // True once the user signed out or this screen went away.
    bool isStale() =>
        !mounted ||
        !identical(tasks, _tasksController) ||
        scheduler.lifecycleEpoch != epoch ||
        auth.phase != phase;
    void report(String message) {
      if (!isStale()) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    }

    void rename(String title) {
      if (!isStale()) {
        _chatController?.renameCreatedItem(proposalId, title);
        _homeController?.renameCreatedItem(proposalId, title);
      }
    }

    _editingCreated = true;
    try {
      final Widget form = switch (item.kind) {
        CreatedKind.task => TaskFormSheet(
          controller: tasks,
          task: await tasks.fetchTask(item.id),
          onSaved: (task) => rename(task.title),
        ),
        CreatedKind.reminder => ReminderFormSheet(
          controller: tasks,
          reminder: await tasks.fetchReminder(item.id),
          onSaved: (reminder) => rename(reminder.title),
        ),
      };
      if (!mounted || isStale()) {
        return;
      }
      _dropFocus();
      await showTasksSheet(context, form);
    } on ApiException catch (e) {
      report(
        e.statusCode == 404
            ? 'This ${item.kind.name} no longer exists.'
            : e.message,
      );
    } catch (e) {
      report(e.toString());
    } finally {
      _editingCreated = false;
    }
  }

  void _openFinance({
    FinanceEntryPoint entry = FinanceEntryPoint.transactions,
  }) {
    final auth = widget.authController;
    if (auth == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Sign in to use Finance.')));
      return;
    }
    if (_financeRoute != null) {
      return;
    }
    if (_selectedIndex == 1) {
      _chatController?.stopVoiceInteraction();
    }
    final finance = FinanceController(
      apiClient: auth.apiClient,
      onWorkspaceMutated: () => _homeController?.load(),
    );
    final route = MaterialPageRoute<void>(
      builder: (_) => FinanceShell(controller: finance, initialEntry: entry),
    );
    _financeRoute = route;
    _dropFocus();
    Navigator.of(context).push(route);
    route.completed.whenComplete(() {
      finance.dispose();
      if (identical(_financeRoute, route)) {
        _financeRoute = null;
      }
      _homeController?.load();
    });
  }

  /// Forgets the focused field, which would open the keyboard again when the
  /// user comes back to this screen.
  void _dropFocus() => FocusManager.instance.primaryFocus?.unfocus();

  void _openCalendar() {
    final auth = widget.authController;
    if (auth == null || _calendarRoute != null) {
      return;
    }
    final route = MaterialPageRoute<void>(
      builder: (_) => CalendarWeekScreen(apiClient: auth.apiClient),
    );
    _calendarRoute = route;
    _dropFocus();
    Navigator.of(context).push(route);
    route.completed.whenComplete(() {
      if (identical(_calendarRoute, route)) {
        _calendarRoute = null;
      }
    });
  }

  /// Closes the Finance section when the session it belongs to goes away.
  void _removeFinanceRoute() {
    final route = _financeRoute;
    _financeRoute = null;
    _removeRoute(route);
  }

  void _removeCalendarRoute() {
    final route = _calendarRoute;
    _calendarRoute = null;
    _removeRoute(route);
  }

  void _removeRoute(Route<void>? route) {
    if (route == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final navigator = route.navigator;
      if (navigator != null && route.isActive) {
        navigator.popUntil((other) => identical(other, route));
        navigator.removeRoute(route);
      }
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
          onOpenAiSettings: _openAiSettings,
          onScanReceipt: _handleScanReceipt,
          onOpenFinance: (entry) => _openFinance(entry: entry),
          onOpenCalendar: _openCalendar,
          onEditCreated: _editCreated,
          onRefresh: _refreshHome,
          tasksController: _tasksController,
        )
      else
        _PlaceholderTabView(spec: _tabs[0]),
      if (_chatController != null)
        ChatScreen(
          controller: _chatController!,
          onOpenAiSettings: _openAiSettings,
          onEditCreated: _editCreated,
        )
      else
        _PlaceholderTabView(spec: _tabs[1]),
      if (_tasksController != null)
        TasksScreen(controller: _tasksController!)
      else
        _PlaceholderTabView(spec: _tabs[2]),
      if (_profileController != null && authController != null)
        ProfileScreen(
          controller: _profileController!,
          authController: authController,
          initiallyShowAdvanced: _profileAdvancedExpanded,
        )
      else
        _PlaceholderTabView(spec: _tabs[3]),
    ];

    return Scaffold(
      backgroundColor: tokens.bgCanvas,
      body: Column(
        children: [
          Expanded(
            child: IndexedStack(index: _selectedIndex, children: tabViews),
          ),
          if (authController != null)
            BackupNotice(authController: authController),
        ],
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.bgNav,
          border: Border(top: BorderSide(color: tokens.borderSubtle)),
        ),
        child: NavigationBar(
          height: JarvisSpacing.navBarHeight,
          backgroundColor: tokens.bgNav,
          selectedIndex: _selectedIndex < _financeDestination
              ? _selectedIndex
              : _selectedIndex + 1,
          onDestinationSelected: (destination) {
            if (destination == _financeDestination) {
              _openFinance();
              return;
            }
            final index = destination < _financeDestination
                ? destination
                : destination - 1;
            if (_selectedIndex == 1 && index != 1) {
              _chatController?.stopVoiceInteraction();
            }
            _dropFocus();
            setState(() {
              _selectedIndex = index;
              if (index != 3) {
                _profileAdvancedExpanded = false;
              }
            });
          },
          destinations: [
            for (final tab in _tabs.take(_financeDestination))
              NavigationDestination(
                icon: Icon(tab.icon),
                selectedIcon: Icon(tab.selectedIcon),
                label: tab.label,
              ),
            const NavigationDestination(
              icon: Icon(Icons.account_balance_wallet_outlined),
              label: 'Finance',
            ),
            for (final tab in _tabs.skip(_financeDestination))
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
  const _PlaceholderTabView({required this.spec});

  final _TabSpec spec;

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
