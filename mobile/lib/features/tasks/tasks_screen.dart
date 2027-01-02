import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/models/habit_item.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/staying_order.dart';
import '../habits/habit_detail_screen.dart';
import '../habits/habit_labels.dart';
import '../habits/habits_controller.dart';
import 'reminder_form_sheet.dart';
import 'reminder_row.dart';
import 'task_detail_screen.dart';
import 'task_filter_sheet.dart';
import 'task_filters.dart';
import 'task_form_screen.dart';
import 'task_history_screen.dart';
import 'task_labels.dart';
import 'task_row.dart';
import 'tasks_controller.dart';
import 'tasks_format.dart';

/// Tasks, to-dos and reminders, each in a tab of its own.
class TasksScreen extends StatefulWidget {
  const TasksScreen({
    super.key,
    required this.controller,
    this.habitsController,
    this.isShown = true,
  });

  /// Whether the page is the one in view.
  final bool isShown;

  final TasksController controller;

  /// Its reminders are listed with the repeating ones.
  final HabitsController? habitsController;

  @override
  State<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends State<TasksScreen> with WidgetsBindingObserver {
  final TextEditingController _search = TextEditingController();
  final TextEditingController _newTodo = TextEditingController();
  bool _isSearching = false;
  bool _isAdding = false;

  TasksController get _controller => widget.controller;

  /// A finished line keeps its place until the page is read anew.
  final StayingOrder _titleOrder = StayingOrder();
  final Map<String, StayingOrder> _groupOrders = {};
  final StayingOrder _todayOrder = StayingOrder();
  final StayingOrder _somedayOrder = StayingOrder();
  TaskFilters? _keptFilters;
  TasksTab? _keptTab;
  late final AppLifecycleListener _lifecycle;

  /// Lets the finished lines go, without motion.
  void _dropFinished() {
    _titleOrder.clear();
    _groupOrders.clear();
    _todayOrder.clear();
    _somedayOrder.clear();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lifecycle = AppLifecycleListener(onShow: () => setState(_dropFinished));
    _loadOnce();
  }

  @override
  void didUpdateWidget(covariant TasksScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _loadOnce();
    }
    if (widget.isShown && !oldWidget.isShown) {
      _dropFinished();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _lifecycle.dispose();
    _search.dispose();
    _newTodo.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _controller.refreshNotificationSync();
    }
  }

  void _loadOnce() {
    if (!_controller.hasLoaded && !_controller.isLoading) {
      _controller.load();
    }
  }

  void _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  void _openTask(TaskItem task) =>
      _open(TaskDetailScreen(controller: _controller, task: task));

  void _openFilters() =>
      showTasksSheet(context, TaskFilterSheet(controller: _controller));

  void _add() => _controller.tab == TasksTab.reminders
      ? showTasksSheet(context, ReminderFormSheet(controller: _controller))
      : _open(TaskFormScreen(controller: _controller));

  void _setSearching(bool isSearching) {
    _search.clear();
    setState(() => _isSearching = isSearching);
  }

  Future<void> _addTodo() async {
    final title = _newTodo.text.trim();
    if (_isAdding || title.isEmpty) {
      return;
    }
    _isAdding = true;
    final created = await _controller.createTask(title: title, kind: 'todo');
    _isAdding = false;
    if (created != null && mounted) {
      _newTodo.clear();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_controller, widget.habitsController]),
    builder: (context, _) {
      final tab = _controller.tab;
      if (tab != _keptTab) {
        _keptTab = tab;
        _dropFinished();
      }
      final isSearching = _isSearching && tab == TasksTab.tasks;
      return AddButtonScope(
        page: tab,
        builder: (context, isShown) => Scaffold(
          floatingActionButton: tab == TasksTab.todos || isSearching
              ? null
              : AddButton(
                  key: const Key('tasks_add'),
                  isShown: isShown,
                  tooltip: tab == TasksTab.tasks
                      ? tr('New task', 'Tugas baru')
                      : tr('New reminder', 'Pengingat baru'),
                  onPressed: _add,
                ),
          body: SafeArea(
            bottom: false,
            child: RefreshIndicator(
              onRefresh: () {
                setState(_dropFinished);
                return _controller.load();
              },
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.only(bottom: 96),
                children: [
                  if (isSearching) _buildSearch() else _buildTitle(tab),
                  if (!isSearching) ...[
                    PageTabs(
                      tabs: [
                        (
                          key: const Key('tasks_tab_tasks'),
                          label: tr('Tasks', 'Tugas'),
                        ),
                        (key: const Key('tasks_tab_todos'), label: 'To-do'),
                        (
                          key: const Key('tasks_tab_reminders'),
                          label: tr('Reminders', 'Pengingat'),
                        ),
                      ],
                      selected: tab.index,
                      onSelect: (index) =>
                          _controller.setTab(TasksTab.values[index]),
                    ),
                    if (tab == TasksTab.tasks)
                      _buildFilters()
                    else
                      const SizedBox(height: 12),
                  ],
                  for (final card in _buildCards(tab, isSearching))
                    PageItem(child: card),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _buildTitle(TasksTab tab) => PageTitle(
    tr('Plan', 'Rencana'),
    actions: [
      if (tab == TasksTab.tasks)
        IconButton(
          key: const Key('tasks_search'),
          tooltip: tr('Search', 'Cari'),
          onPressed: () => _setSearching(true),
          icon: const Icon(LucideIcons.search),
        )
      else
        IconButton(
          key: const Key('tasks_history'),
          tooltip: tr('History', 'Riwayat'),
          onPressed: () => _open(
            TaskHistoryScreen(
              controller: _controller,
              showsReminders: tab == TasksTab.reminders,
            ),
          ),
          icon: const Icon(LucideIcons.history),
        ),
    ],
  );

  Widget _buildSearch() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
    child: TextField(
      key: const Key('tasks_search_field'),
      controller: _search,
      autofocus: true,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: tr('Search all tasks', 'Cari di semua tugas'),
        prefixIcon: const Icon(LucideIcons.search, size: 20),
        suffixIcon: IconButton(
          key: const Key('tasks_search_close'),
          tooltip: tr('Close', 'Tutup'),
          onPressed: () => _setSearching(false),
          icon: const Icon(LucideIcons.x),
        ),
      ),
      onChanged: (_) => setState(() {}),
    ),
  );

  Widget _buildFilters() {
    final filters = _controller.filters;
    final courses = filters.courses;
    final pills = [
      (
        key: 'status',
        label: filters.showsEveryStatus
            ? tr('Every status', 'Semua status')
            : filters.showsOpenOnly
            ? tr('Unfinished', 'Belum selesai')
            : taskStatuses
                  .where(filters.statuses.contains)
                  .map(taskStatusLabel)
                  .join(', '),
        isActive: !filters.showsEveryStatus,
      ),
      if (courses.isNotEmpty || _controller.courses.isNotEmpty)
        (
          key: 'course',
          label: switch (courses.length) {
            0 => tr('Category', 'Kategori'),
            1 => courses.single,
            final count => tr('$count categories', '$count kategori'),
          },
          isActive: courses.isNotEmpty,
        ),
      (
        key: 'given',
        label: filters.given == GivenRange.any
            ? tr('Given', 'Diberikan')
            : givenRangeLabel(filters),
        isActive: filters.given != GivenRange.any,
      ),
      (
        key: 'sort',
        label: switch (filters.sort) {
          TaskSort.due => tr('Sort: deadline', 'Urut: tenggat'),
          TaskSort.given => tr('Sort: date given', 'Urut: diberikan'),
          TaskSort.course => tr('Sort: category', 'Urut: kategori'),
        },
        isActive: false,
      ),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: Row(
        children: [
          for (final (index, pill) in pills.indexed) ...[
            if (index > 0) const SizedBox(width: 8),
            MenuPill(
              key: Key('tasks_filter_${pill.key}'),
              label: pill.label,
              isActive: pill.isActive,
              onTap: _openFilters,
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildCards(TasksTab tab, bool isSearching) {
    final error = _controller.errorMessage;
    final hasData =
        _controller.tasks.isNotEmpty || _controller.reminders.isNotEmpty;
    return [
      if (error != null)
        NoticeCard(
          icon: LucideIcons.circleAlert,
          hue: JarvisHue.red,
          title: tr('Something went wrong', 'Ada yang gagal'),
          subtitle: error,
          action: tr('Try again', 'Coba lagi'),
          actionKey: const Key('tasks_retry'),
          onAction: _controller.load,
        ),
      if (!_controller.hasLoaded)
        const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()),
        )
      else if (error == null || hasData)
        ...switch (tab) {
          _ when isSearching => _buildResults(),
          TasksTab.tasks => _buildTasks(),
          TasksTab.todos => _buildTodos(),
          TasksTab.reminders => _buildReminders(),
        },
    ];
  }

  List<TaskItem> _staying(StayingOrder order, List<TaskItem> todos) => [
    for (final id in order.arrange(
      [for (final todo in todos) todo.id],
      stays: (id) => _controller.taskById(id)?.isDone ?? false,
    ))
      ?_controller.taskById(id),
  ];

  TaskRow _buildTask(TaskItem task) => TaskRow(
    key: Key('task_${task.id}'),
    controller: _controller,
    task: task,
    onTap: () => _openTask(task),
  );

  List<Widget> _buildResults() {
    final text = _search.text.trim();
    if (text.isEmpty) {
      return [
        EmptyText(
          tr(
            'Finds titles, notes and categories, also of finished tasks.',
            'Mencari judul, catatan, dan kategori, juga pada tugas yang '
                'sudah selesai.',
          ),
        ),
      ];
    }
    final found = _controller.searchTasks(text);
    return [
      if (found.isEmpty)
        EmptyText(
          tr('No task with “$text”.', 'Tidak ada tugas dengan “$text”.'),
        )
      else
        AppCard(
          isPlain: true,
          children: [for (final task in found) _buildTask(task)],
        ),
    ];
  }

  List<Widget> _buildTasks() {
    final groups = _controller.taskGroups;
    final loaded = _controller.tasks.length;
    final filters = _controller.filters;
    final isFiltered =
        !filters.showsOpenOnly ||
        filters.courses.isNotEmpty ||
        filters.given != GivenRange.any;
    if (!identical(filters, _keptFilters)) {
      _keptFilters = filters;
      _dropFinished();
    }
    final open = {for (final group in groups) group.title: group.tasks};
    final shown = {
      for (final group in groups)
        for (final task in group.tasks) task.id,
    };
    // A finished task stays in its group; one that only moved does not.
    bool stays(String id) =>
        !shown.contains(id) && (_controller.taskById(id)?.isDone ?? false);
    final titles = _titleOrder.arrange(
      [...open.keys],
      stays: (title) => _groupOrders[title]?.shown.any(stays) ?? false,
    );
    List<TaskItem> lines(String title) => [
      for (final id in (_groupOrders[title] ??= StayingOrder()).arrange([
        for (final task in open[title] ?? <TaskItem>[]) task.id,
      ], stays: stays))
        ?_controller.taskById(id),
    ];
    return [
      for (final title in titles)
        AppCard(
          key: ValueKey(('tasks_group', title)),
          isPlain: true,
          title: title,
          trailing: MutedText('${open[title]?.length ?? 0}'),
          children: [for (final task in lines(title)) _buildTask(task)],
        ),
      if (titles.isEmpty)
        if (isFiltered)
          NoticeCard(
            icon: LucideIcons.listFilter,
            hue: JarvisHue.blue,
            title: tr('No task fits the filter', 'Tidak ada yang cocok'),
            action: tr('Reset', 'Atur ulang'),
            actionKey: const Key('tasks_filter_reset'),
            onAction: () => _controller.setFilters(const TaskFilters()),
          )
        else
          AppCard(
            title: tr('No open task', 'Tidak ada tugas'),
            children: [
              EmptyText(
                tr(
                  'Write down a task with the plus button.',
                  'Catat tugas dengan tombol tambah.',
                ),
              ),
            ],
          ),
      if (_controller.taskTotal > loaded)
        Text(
          tr(
            'Showing $loaded of ${_controller.taskTotal} tasks.',
            'Menampilkan $loaded dari ${_controller.taskTotal} tugas.',
          ),
          key: const Key('tasks_truncated_note'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
    ];
  }

  Widget _buildTodoCard(
    String title,
    List<TaskItem> todos, {
    required Widget? trailing,
    required String empty,
  }) => AppCard(
    isPlain: true,
    title: title,
    trailing: trailing,
    children: [
      if (todos.isEmpty)
        EmptyText(empty)
      else
        for (final todo in todos)
          TodoRow(
            key: Key('todo_${todo.id}'),
            controller: _controller,
            task: todo,
            onTap: () =>
                _open(TaskFormScreen(controller: _controller, task: todo)),
          ),
    ],
  );

  List<Widget> _buildTodos() {
    final today = _staying(_todayOrder, _controller.todosOf('todo'));
    final someday = _staying(_somedayOrder, _controller.todosOf('someday'));
    final done = today.where((todo) => todo.isDone).length;
    return [
      Material(
        color: context.jarvis.bgSurface,
        borderRadius: BorderRadius.circular(26),
        child: Padding(
          padding: const EdgeInsets.only(left: 4),
          child: AddField(
            fieldKey: const Key('todo_new_field'),
            buttonKey: const Key('todo_add'),
            controller: _newTodo,
            hint: tr('Write a to-do', 'Tulis to-do'),
            onAdd: _addTodo,
            isFilled: true,
          ),
        ),
      ),
      _buildTodoCard(
        tr('Today', 'Hari ini'),
        today,
        trailing: today.isEmpty
            ? null
            : MutedText(formatDone(done, today.length)),
        empty: tr('Nothing left for today.', 'Tidak ada lagi untuk hari ini.'),
      ),
      _buildTodoCard(
        tr('Someday', 'Lain kali'),
        someday,
        trailing: someday.isEmpty ? null : MutedText('${someday.length}'),
        empty: tr(
          'Open a to-do to move it here.',
          'Buka sebuah to-do untuk memindahkannya ke sini.',
        ),
      ),
    ];
  }

  List<Widget> _buildReminders() {
    final now = DateTime.now();
    final rung = <ReminderItem>[];
    final today = <ReminderItem>[];
    final tomorrow = <ReminderItem>[];
    final later = <ReminderItem>[];
    final repeating = <ReminderItem>[];
    for (final reminder in _controller.currentReminders) {
      final days = daysBetween(now, reminder.nextTime.toLocal());
      final group = reminder.isRepeating
          ? repeating
          : !reminder.remindAt.isAfter(now)
          ? rung
          : days == 0
          ? today
          : days == 1
          ? tomorrow
          : later;
      group.add(reminder);
    }
    final habits = [
      for (final habit in widget.habitsController?.habits ?? <HabitItem>[])
        if (habit.remindTime != null) habit,
    ];
    final groups = [
      (tr('Already rang', 'Sudah berbunyi'), rung),
      (tr('Today', 'Hari ini'), today),
      (tr('Tomorrow', 'Besok'), tomorrow),
      (tr('Later', 'Nanti'), later),
    ];
    final synced = _controller.syncedAlarmsCount;
    final upcoming = _controller.upcomingRemindersCount;
    final loaded = _controller.reminders.length;
    return [
      if (_controller.showNotificationPermissionWarning)
        NoticeCard(
          key: const Key('reminder_permission_banner'),
          icon: LucideIcons.bellOff,
          hue: JarvisHue.orange,
          title: tr('Notifications are off', 'Notifikasi belum diizinkan'),
          subtitle: tr(
            'Reminders cannot ring yet',
            'Pengingat belum bisa berbunyi',
          ),
          action: tr('Allow', 'Izinkan'),
          actionKey: const Key('reminder_permission_enable_button'),
          onAction: _controller.requestNotificationPermission,
        )
      else if (synced < upcoming)
        NoticeCard(
          icon: LucideIcons.bellOff,
          hue: JarvisHue.orange,
          title: tr('Not every reminder is set', 'Belum semua terpasang'),
          subtitle: tr(
            '$synced of $upcoming reminders are set on this phone',
            '$synced dari $upcoming pengingat terpasang di HP ini',
          ),
        ),
      for (final (title, reminders) in groups)
        if (reminders.isNotEmpty)
          AppCard(
            isPlain: true,
            title: title,
            children: [
              for (final reminder in reminders)
                ReminderRow(
                  controller: _controller,
                  reminder: reminder,
                  showsDay: reminders != tomorrow,
                ),
            ],
          ),
      if (repeating.isNotEmpty || habits.isNotEmpty)
        AppCard(
          isPlain: true,
          title: tr('Repeating', 'Berulang'),
          children: [
            for (final reminder in repeating)
              ReminderRow(controller: _controller, reminder: reminder),
            for (final habit in habits) _buildHabit(habit),
          ],
        ),
      if (_controller.currentReminders.isEmpty && habits.isEmpty)
        AppCard(
          title: tr('No reminders', 'Tidak ada pengingat'),
          children: [
            EmptyText(
              tr(
                'Set one with the plus button, or ask $assistantName.',
                'Buat dengan tombol tambah, atau minta ke $assistantName.',
              ),
            ),
          ],
        ),
      if (_controller.reminderTotal > loaded)
        Text(
          tr(
            'Showing $loaded of ${_controller.reminderTotal} reminders.',
            'Menampilkan $loaded dari ${_controller.reminderTotal} pengingat.',
          ),
          key: const Key('reminders_truncated_note'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
    ];
  }

  Widget _buildHabit(HabitItem habit) {
    final icon = habitIconOf(habit.icon);
    return AppRow(
      key: Key('reminder_habit_${habit.id}'),
      minHeight: 60,
      leading: IconBubble(icon.icon, habitHue(habit)),
      title: habit.name,
      subtitle:
          '${tr('Habit', 'Kebiasaan')}, '
          '${habit.weekdays.length == 7 ? tr('every day', 'setiap hari') : formatWeekdays(habit.weekdays)}',
      trailing: MutedText(formatRemindTime(habit.remindTime!)),
      onTap: () => _open(
        HabitDetailScreen(
          controller: widget.habitsController!,
          habitId: habit.id,
        ),
      ),
    );
  }
}
