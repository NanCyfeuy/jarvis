import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/card_item.dart';
import '../../core/models/class_item.dart';
import '../../core/models/debt_models.dart';
import '../../core/models/subscription_models.dart';
import '../../core/models/domain_models.dart';
import '../../core/models/event_item.dart';
import '../../core/models/habit_item.dart';
import '../../core/models/note_item.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../shared/widgets/app_ui.dart';
import '../cards/card_labels.dart';
import '../classes/class_labels.dart';
import '../finance/activity_widgets.dart';
import '../habits/habit_labels.dart';
import '../health/health_labels.dart';
import '../../core/utils/moods.dart';
import '../notes/note_text.dart';
import '../notes/notes_controller.dart';
import '../tasks/task_labels.dart';

/// What the search looks through, in the order of its results.
enum SearchKind {
  tasks,
  notes,
  decks,
  cards,
  events,
  classes,
  grades,
  transactions,
  debts,
  subscriptions,
  journal,
  health,
  habits;

  String get label => switch (this) {
    tasks => tr('Tasks', 'Tugas'),
    notes => tr('Notes', 'Catatan'),
    decks => tr('Decks', 'Dek'),
    cards => tr('Flash cards', 'Kartu hafalan'),
    events => tr('Activities', 'Kegiatan'),
    classes => tr('Classes', 'Jadwal'),
    grades => tr('Grades', 'Nilai'),
    transactions => tr('Money', 'Uang'),
    debts => tr('Debts', 'Utang'),
    subscriptions => tr('Subscriptions', 'Langganan'),
    journal => tr('Journal', 'Jurnal'),
    health => tr('Health', 'Kesehatan'),
    habits => tr('Habits', 'Kebiasaan'),
  };
}

/// A result, ready to be shown.
typedef _Hit = ({
  String id,
  IconData icon,
  JarvisHue hue,
  String title,
  String subtitle,
  String Function()? amount,
  Future<void> Function() open,
});

typedef _Group = ({List<_Hit> hits, int total});

/// One field that finds what the user has written down.
class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    required this.apiClient,
    required this.onOpenTask,
    required this.onOpenNote,
    required this.onOpenDeck,
    required this.onOpenCard,
    required this.onOpenEvent,
    required this.onOpenClass,
    required this.onOpenGrade,
    required this.onOpenTransaction,
    required this.onOpenDebt,
    required this.onOpenSubscription,
    required this.onOpenJournal,
    required this.onOpenHealth,
    required this.onOpenHabit,
    this.kind,
  });

  final JarvisApiClient apiClient;

  /// Each ends when the user is back.
  final Future<void> Function(TaskItem task) onOpenTask;
  final Future<void> Function(NoteItem note) onOpenNote;
  final Future<void> Function(CardDeck deck) onOpenDeck;
  final Future<void> Function(FlashCard card, String deckId) onOpenCard;
  final Future<void> Function(EventItem item) onOpenEvent;
  final Future<void> Function(ClassItem item) onOpenClass;
  final Future<void> Function(String gradeId) onOpenGrade;
  final Future<void> Function(FinanceTransactionItem transaction)
  onOpenTransaction;
  final Future<void> Function(String debtId) onOpenDebt;
  final Future<void> Function(String subscriptionId) onOpenSubscription;
  final Future<void> Function(DateTime day) onOpenJournal;
  final Future<void> Function() onOpenHealth;
  final Future<void> Function(HabitItem habit) onOpenHabit;

  /// The only kind that is shown at first. Null shows all.
  final SearchKind? kind;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  static const _delay = Duration(milliseconds: 300);
  static const _limit = 50;

  /// Shown of each kind while all are shown.
  static const _few = 5;

  final TextEditingController _field = TextEditingController();
  final FocusNode _focus = FocusNode();
  Timer? _timer;
  int _latest = 0;
  bool _isSearching = false;
  String? _error;

  late SearchKind? _kind = widget.kind;

  /// The words that [_groups] belong to.
  List<String> _words = const [];
  Map<SearchKind, _Group>? _groups;

  @override
  void dispose() {
    _timer?.cancel();
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    _timer?.cancel();
    if (text.trim().isEmpty) {
      _search();
    } else {
      _timer = Timer(_delay, _search);
    }
    // The button that empties the field comes and goes.
    setState(() {});
  }

  Future<void> _search() async {
    _timer?.cancel();
    final number = ++_latest;
    final query = _field.text.trim();
    if (query.isEmpty) {
      setState(() {
        _groups = null;
        _error = null;
        _isSearching = false;
      });
      return;
    }
    setState(() => _isSearching = true);
    try {
      final decoded = await widget.apiClient.getJson(
        '/api/v1/search',
        queryParameters: {'q': query, 'limit': '$_limit'},
      );
      if (!mounted || number != _latest) {
        return;
      }
      setState(() {
        _words = query.split(RegExp(r'\s+'));
        _groups = {
          for (final kind in SearchKind.values)
            kind: _readGroup(kind, decoded is Map ? decoded[kind.name] : null),
        };
        _error = null;
        _isSearching = false;
      });
    } catch (error) {
      if (mounted && number == _latest) {
        setState(() {
          _error = describeError(error);
          _isSearching = false;
        });
      }
    }
  }

  _Group _readGroup(SearchKind kind, Object? json) {
    final items = json is Map ? json['items'] : null;
    final hits = [
      if (items is List)
        for (final item in items.whereType<Map>())
          _readHit(kind, item.cast<String, dynamic>()),
    ];
    final total = json is Map ? json['total'] : null;
    return (hits: hits, total: total is int ? total : hits.length);
  }

  /// Whether a word is in what a row shows anyway.
  bool _shows(String text) {
    final lower = text.toLowerCase();
    return _field.text
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .any((word) => word.isNotEmpty && lower.contains(word));
  }

  _Hit _readHit(SearchKind kind, Map<String, dynamic> json) {
    /// The place of the hit takes a line of its own when no other shows it.
    String describe(String title, List<String> facts, String? text) {
      final line = facts.where((fact) => fact.isNotEmpty).join(' · ');
      final more = text?.trim().replaceAll(RegExp(r'\s+'), ' ') ?? '';
      return more.isEmpty || _shows('$title $line')
          ? line
          : [if (line.isNotEmpty) line, more].join('\n');
    }

    switch (kind) {
      case SearchKind.tasks:
        final task = TaskItem.fromJson(json);
        final day = task.isDone
            ? task.completedAt ?? task.updatedAt
            : task.dueAt;
        return (
          id: task.id,
          icon: LucideIcons.listChecks,
          hue: JarvisHue.blue,
          title: task.title,
          subtitle: describe(task.title, [
            if (task.kind != 'task') 'To-do',
            if (day != null)
              '${task.isDone ? tr('Done', 'Selesai') : tr('Due', 'Tenggat')} '
                  '${formatShortDay(day.toLocal())}'
            else if (task.kind == 'task')
              taskStatusLabel(task.status),
            task.projectTag?.trim() ?? '',
          ], task.description),
          amount: null,
          open: () => widget.onOpenTask(task),
        );
      case SearchKind.notes:
        final note = NoteItem.fromJson(json);
        return (
          id: note.id,
          icon: LucideIcons.notebookPen,
          hue: JarvisHue.green,
          title: noteName(note),
          subtitle: describe(note.name, [
            if (note.isArchived) tr('Archived', 'Diarsipkan'),
            noteCourse(note.course),
            formatShortDay(note.createdAt.toLocal()),
            if (note.photoIds.isNotEmpty) tr('photo', 'foto'),
          ], note.preview),
          amount: null,
          open: () => widget.onOpenNote(note),
        );
      case SearchKind.decks:
        final deck = CardDeck.fromJson(json);
        return (
          id: deck.id,
          icon: LucideIcons.layers,
          hue: JarvisHue.violet,
          title: deck.name,
          subtitle: [?deck.course, countCards(deck.cards)].join(' · '),
          amount: null,
          open: () => widget.onOpenDeck(deck),
        );
      case SearchKind.cards:
        final card = FlashCard.fromJson(json);
        return (
          id: card.id,
          icon: LucideIcons.layers,
          hue: JarvisHue.violet,
          title: card.question,
          subtitle: describe(card.question, [
            '${json['deck'] ?? ''}',
          ], '${json['preview'] ?? card.answer}'),
          amount: null,
          open: () => widget.onOpenCard(card, '${json['deck_id']}'),
        );
      case SearchKind.events:
        final item = EventItem.fromJson(json);
        final start = item.start;
        return (
          id: item.id,
          icon: LucideIcons.calendarDays,
          hue: JarvisHue.blue,
          title: item.title,
          subtitle: describe(item.title, [
            '${formatShortDay(item.day)}'
                '${start == null ? '' : ' ${formatMinutes(start)}'}',
            if (item.repeat != null)
              eventRepeatLabel(item.repeat, item.repeatEvery),
            item.place ?? '',
          ], item.note),
          amount: null,
          open: () => widget.onOpenEvent(item),
        );
      case SearchKind.classes:
        final item = ClassItem.fromJson(json);
        return (
          id: item.id,
          icon: LucideIcons.calendarDays,
          hue: JarvisHue.cyan,
          title: item.course,
          subtitle: describe(item.course, [
            '${weekdayName(item.weekday)} ${formatMinutes(item.start)}',
            item.place ?? '',
          ], item.note),
          amount: null,
          open: () => widget.onOpenClass(item),
        );
      case SearchKind.grades:
        final id = '${json['id']}';
        final letter = json['letter'];
        return (
          id: id,
          icon: LucideIcons.graduationCap,
          hue: JarvisHue.orange,
          title: '${json['course']}',
          subtitle: [
            json['semester'] ?? tr('Without a semester', 'Tanpa semester'),
            letter == null
                ? tr('No grade yet', 'Belum ada nilai')
                : tr('Grade $letter', 'Nilai $letter'),
          ].join(' · '),
          amount: null,
          open: () => widget.onOpenGrade(id),
        );
      case SearchKind.transactions:
        final transaction = FinanceTransactionItem.fromJson(json);
        return (
          id: transaction.id,
          icon: LucideIcons.wallet,
          hue: JarvisHue.green,
          title: transaction.description,
          subtitle: describe(transaction.description, [
            formatShortDay(transaction.occurredAt.toLocal()),
            '${json['wallet_name'] ?? ''}',
          ], transaction.notes),
          // Read when it is drawn, as amounts can be hidden meanwhile.
          amount: () => signedMoney(
            transaction.txType == 'income'
                ? transaction.amount
                : -transaction.amount,
            transaction.currency,
          ),
          open: () => widget.onOpenTransaction(transaction),
        );
      case SearchKind.debts:
        final debt = DebtItem.fromJson(json);
        return (
          id: debt.id,
          icon: LucideIcons.handCoins,
          hue: JarvisHue.orange,
          title: debt.person,
          subtitle: describe(debt.person, [
            debt.isLent
                ? tr('Lent', 'Dipinjam orang')
                : tr('Borrowed', 'Saya pinjam'),
            formatShortDay(debt.occurredOn),
            if (debt.isSettled) tr('Paid', 'Lunas'),
          ], debt.note),
          amount: () => signedMoney(
            debt.isLent ? debt.amount : -debt.amount,
            debt.currency,
          ),
          open: () => widget.onOpenDebt(debt.id),
        );
      case SearchKind.subscriptions:
        final item = SubscriptionItem.fromJson(json);
        final due = item.nextDueOn;
        return (
          id: item.id,
          icon: LucideIcons.calendarSync,
          hue: JarvisHue.violet,
          title: item.name,
          subtitle: [
            if (!item.isActive)
              tr('Paused', 'Dijeda')
            else if (due != null)
              formatShortDay(due),
            everyPeriod(item.frequency, item.interval),
          ].join(' · '),
          amount: () => shownMoney(item.amount, item.currency),
          open: () => widget.onOpenSubscription(item.id),
        );
      case SearchKind.journal:
        final day = DateTime.parse('${json['day']}');
        final mood = json['mood'];
        return (
          id: dateOnly(day),
          icon: LucideIcons.bookHeart,
          hue: JarvisHue.orange,
          title: [
            formatShortDay(day),
            if (mood is int) '${moodEmoji(mood)} ${moodLabel(mood)}',
          ].join(' · '),
          subtitle: '${json['excerpt'] ?? ''}',
          amount: null,
          open: () => widget.onOpenJournal(day),
        );
      case SearchKind.health:
        final value = (json['value'] as num).toDouble();
        final (icon, hue, title, amount) = switch (json['kind']) {
          'sleep' => (
            LucideIcons.moon,
            JarvisHue.violet,
            tr('Sleep', 'Tidur'),
            formatLength(value.round()),
          ),
          'water' => (
            LucideIcons.droplet,
            JarvisHue.cyan,
            tr('Water', 'Air minum'),
            formatGlasses(value.round()),
          ),
          _ => (
            LucideIcons.scale,
            JarvisHue.green,
            tr('Weight', 'Berat badan'),
            '${formatKg(value)} kg',
          ),
        };
        return (
          id: '${json['kind']}',
          icon: icon,
          hue: hue,
          title: title,
          subtitle:
              '$amount · ${formatShortDay(DateTime.parse('${json['day']}'))}',
          amount: null,
          open: widget.onOpenHealth,
        );
      case SearchKind.habits:
        final habit = HabitItem.fromJson(json);
        final icon = habitIconOf(habit.icon);
        return (
          id: habit.id,
          icon: icon.icon,
          hue: habitHue(habit),
          title: habit.name,
          subtitle: formatWeekdays(habit.weekdays),
          amount: null,
          open: () => widget.onOpenHabit(habit),
        );
    }
  }

  Future<void> _open(_Hit hit) async {
    _focus.unfocus();
    await hit.open();
    if (mounted) {
      // It may have been changed or deleted.
      await _search();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: IconButton(
        tooltip: tr('Back', 'Kembali'),
        onPressed: () => Navigator.of(context).maybePop(),
        icon: const Icon(LucideIcons.arrowLeft),
      ),
      titleSpacing: 0,
      title: Padding(
        padding: const EdgeInsets.only(right: 16),
        child: TextField(
          key: const Key('search_field'),
          controller: _field,
          focusNode: _focus,
          autofocus: true,
          maxLength: 200,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: tr('Search', 'Cari'),
            counterText: '',
            isDense: true,
            fillColor: context.jarvis.bgSurface,
            contentPadding: const EdgeInsets.symmetric(vertical: 13),
            prefixIcon: const Icon(LucideIcons.search, size: 20),
            suffixIcon: _field.text.isEmpty
                ? null
                : IconButton(
                    key: const Key('search_clear'),
                    tooltip: tr('Clear', 'Kosongkan'),
                    onPressed: () {
                      _field.clear();
                      _onChanged('');
                      _focus.requestFocus();
                    },
                    icon: const Icon(LucideIcons.x, size: 18),
                  ),
          ),
          onChanged: _onChanged,
          onSubmitted: (_) => _search(),
        ),
      ),
    ),
    body: SafeArea(
      top: false,
      child: ListenableBuilder(
        listenable: amountsHidden,
        builder: (context, _) => _buildResults(context),
      ),
    ),
  );

  Widget _buildResults(BuildContext context) {
    final groups = _groups;
    final kinds = [
      for (final kind in SearchKind.values)
        if (kind == _kind || (groups?[kind]?.total ?? 0) > 0) kind,
    ];
    final shown = [
      for (final kind in kinds)
        if ((_kind == null || kind == _kind) &&
            (groups?[kind]?.hits.isNotEmpty ?? false))
          kind,
    ];
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(top: 8, bottom: 24),
      children: [
        if (groups != null && kinds.isNotEmpty) _buildKinds(groups, kinds),
        if (_error case final error?)
          PageItem(
            child: NoticeCard(
              icon: LucideIcons.circleAlert,
              hue: JarvisHue.red,
              title: tr('The search failed', 'Pencarian gagal'),
              subtitle: error,
              action: tr('Try again', 'Coba lagi'),
              actionKey: const Key('search_retry'),
              onAction: _search,
            ),
          )
        else if (groups == null)
          EmptyText(
            _isSearching
                ? ''
                : widget.kind == SearchKind.notes
                ? tr(
                    'Finds words in your notes.',
                    'Menemukan kata di semua catatan Anda.',
                  )
                : tr(
                    'Finds tasks, notes, flash cards, activities, classes, grades, transactions, '
                        'debts, subscriptions, habits, health and your journal.',
                    'Menemukan tugas, catatan, kartu hafalan, kegiatan, jadwal, nilai, transaksi, '
                        'utang, langganan, kebiasaan, kesehatan, dan jurnal.',
                  ),
          )
        else if (shown.isEmpty)
          EmptyText(
            tr(
              'Nothing matches “${_words.join(' ')}”.',
              'Tidak ada yang cocok dengan “${_words.join(' ')}”.',
            ),
          ),
        if (groups != null)
          for (final kind in shown)
            PageItem(child: _buildGroup(context, kind, groups[kind]!)),
      ],
    );
  }

  Widget _buildKinds(Map<SearchKind, _Group> groups, List<SearchKind> kinds) {
    final all = groups.values.fold(0, (sum, group) => sum + group.total);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Row(
        spacing: 8,
        children: [
          for (final kind in [null, ...kinds])
            ChoicePill(
              key: Key('search_kind_${kind?.name ?? 'all'}'),
              label: kind == null
                  ? '${tr('All', 'Semua')} $all'
                  : '${kind.label} ${groups[kind]!.total}',
              isSelected: kind == _kind,
              onTap: () => setState(() => _kind = kind),
            ),
        ],
      ),
    );
  }

  Widget _buildGroup(BuildContext context, SearchKind kind, _Group group) {
    final tokens = context.jarvis;
    final shown = _kind == null ? group.hits.take(_few) : group.hits;
    final hidden = group.total - shown.length;
    return AppCard(
      isPlain: true,
      title: kind.label,
      trailing: _kind == null && hidden > 0
          ? TextButton(
              key: Key('search_more_${kind.name}'),
              onPressed: () => setState(() => _kind = kind),
              child: Text(tr('$hidden more', '$hidden lagi')),
            )
          : null,
      children: [
        for (final hit in shown)
          AppRow(
            key: Key('hit_${hit.id}'),
            leading: IconBubble(hit.icon, hit.hue),
            title: hit.title,
            subtitle: hit.subtitle,
            marked: _words,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hit.amount case final amount?) ...[
                  Flexible(child: MutedText(amount())),
                  const SizedBox(width: 4),
                ],
                Icon(
                  LucideIcons.chevronRight,
                  size: 18,
                  color: tokens.textSecondary,
                ),
              ],
            ),
            onTap: () => _open(hit),
          ),
        if (_kind != null && hidden > 0)
          EmptyText(
            tr(
              '$hidden more. Add a word to find them.',
              '$hidden lagi. Tambah satu kata untuk menemukannya.',
            ),
          ),
      ],
    );
  }
}
