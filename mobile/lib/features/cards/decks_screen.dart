import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/card_item.dart';
import '../../core/network/api_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../tasks/task_labels.dart';
import 'card_labels.dart';
import 'cards_controller.dart';
import 'deck_form_screen.dart';
import 'deck_screen.dart';
import 'review_screen.dart';

/// All decks of flash cards, what waits today, and the reminder.
class DecksScreen extends StatefulWidget {
  const DecksScreen({
    super.key,
    required this.controller,
    required this.courses,
  });

  final CardsController controller;

  /// The courses to choose from.
  final List<String> Function() courses;

  @override
  State<DecksScreen> createState() => _DecksScreenState();
}

class _DecksScreenState extends State<DecksScreen> {
  static const _firstRemindTime = TimeOfDay(hour: 19, minute: 0);

  CardsController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    // Not while the page is built.
    Future.microtask(_controller.load);
  }

  Future<void> _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  Future<void> _addDeck() async {
    final deck = await Navigator.of(context).push(
      MaterialPageRoute<CardDeck>(
        builder: (_) =>
            DeckFormScreen(controller: _controller, courses: widget.courses),
      ),
    );
    if (deck != null && mounted) {
      await _openDeck(deck);
    }
  }

  Future<void> _openDeck(CardDeck deck) => _push(
    DeckScreen(controller: _controller, courses: widget.courses, deck: deck),
  );

  Future<void> _setReminder(TimeOfDay? time) async {
    String two(int number) => '$number'.padLeft(2, '0');
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _controller.setReminder(
        time == null ? null : '${two(time.hour)}:${two(time.minute)}',
      );
    } on ApiException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  Future<void> _pickTime(TimeOfDay? present) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: present ?? _firstRemindTime,
    );
    if (picked != null && mounted) {
      await _setReminder(picked);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) => AddButtonScope(
      page: 0,
      builder: (context, isShown) => Scaffold(
        appBar: SubPageBar(title: tr('Flash cards', 'Kartu hafalan')),
        floatingActionButton: AddButton(
          key: const Key('decks_add'),
          isShown: isShown,
          tooltip: tr('New deck', 'Dek baru'),
          onPressed: _addDeck,
        ),
        body: SafeArea(
          top: false,
          child: RefreshIndicator(
            onRefresh: _controller.load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(top: 8, bottom: 96),
              children: [
                for (final part in _buildParts(context))
                  PageItem(gap: 20, child: part),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  List<Widget> _buildParts(BuildContext context) {
    final overview = _controller.overview;
    final error = _controller.errorMessage;
    return [
      if (error != null)
        NoticeCard(
          icon: LucideIcons.circleAlert,
          hue: JarvisHue.red,
          title: tr('Something went wrong', 'Ada yang gagal'),
          subtitle: error,
          action: tr('Try again', 'Coba lagi'),
          actionKey: const Key('decks_retry'),
          onAction: _controller.load,
        )
      else if (overview == null)
        const Padding(
          padding: EdgeInsets.all(28),
          child: Center(child: CircularProgressIndicator()),
        ),
      if (overview != null && overview.decks.isEmpty)
        AppCard(
          title: tr('No cards yet', 'Belum ada kartu'),
          children: [
            EmptyText(
              tr(
                'A card has a question and its answer. $assistantName asks again '
                    'just before you would forget. Make a deck with the '
                    'button below, or open a note and let the AI make cards '
                    'from it.',
                'Kartu berisi pertanyaan dan jawabannya. $assistantName menanyakannya '
                    'lagi tepat sebelum Anda lupa. Buat dek dengan tombol di '
                    'bawah, atau buka catatan dan minta AI membuatkannya.',
              ),
            ),
          ],
        ),
      if (overview != null && overview.decks.isNotEmpty) ...[
        _buildToday(context, overview),
        AppCard(
          isPlain: true,
          title: tr('Decks', 'Dek'),
          children: [
            for (final deck in overview.decks) _buildDeck(context, deck),
          ],
        ),
        _buildReminder(overview),
      ],
    ];
  }

  Widget _buildToday(BuildContext context, CardOverview overview) {
    final textTheme = Theme.of(context).textTheme;
    final tomorrow = overview.days.length < 2
        ? 0
        : overview.days[1].due - overview.due;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          overview.due == 0
              ? tr('Nothing to review', 'Tidak ada yang perlu diulang')
              : tr(
                  '${countCards(overview.due)} today',
                  '${countCards(overview.due)} hari ini',
                ),
          key: const Key('decks_due'),
          style: textTheme.headlineSmall,
        ),
        if (overview.due == 0)
          Text(
            tomorrow > 0
                ? tr(
                    '${countCards(tomorrow)} tomorrow',
                    '${countCards(tomorrow)} besok',
                  )
                : tr(
                    'New cards can be reviewed at once',
                    'Kartu baru bisa langsung diulang',
                  ),
            style: textTheme.bodySmall,
          )
        else ...[
          const SizedBox(height: 14),
          MainButton(
            key: const Key('decks_review'),
            label: tr('Review', 'Ulangi sekarang'),
            onPressed: () => _push(ReviewScreen(controller: _controller)),
          ),
        ],
      ],
    );
  }

  Widget _buildDeck(BuildContext context, CardDeck deck) => AppRow(
    key: Key('deck_${deck.id}'),
    minHeight: 64,
    leading: IconBubble(
      LucideIcons.layers,
      deck.course == null ? JarvisHue.grey : courseHue(deck.course!),
    ),
    title: deck.name,
    subtitle: [?deck.course, countCards(deck.cards)].join(' · '),
    trailing: MutedText(
      deck.due == 0
          ? tr('Done', 'Selesai')
          : tr('${deck.due} today', '${deck.due} hari ini'),
      color: deck.due == 0 ? null : context.jarvis.brandAccent,
    ),
    onTap: () => _openDeck(deck),
  );

  Widget _buildReminder(CardOverview overview) {
    final parts = overview.remindTime?.split(':').map(int.tryParse).toList();
    final time = parts == null || parts.length != 2 || parts.contains(null)
        ? null
        : TimeOfDay(hour: parts[0]!, minute: parts[1]!);
    return AppCard(
      children: [
        AppRow(
          key: const Key('cards_remind_time'),
          minHeight: 64,
          leading: const Icon(LucideIcons.bell, size: 22),
          title: tr('Reminder', 'Pengingat'),
          subtitle: time == null
              ? tr(
                  'Off. It tells how many cards wait, not what is on them',
                  'Mati. Isinya jumlah kartu yang menunggu, bukan isi kartunya',
                )
              : tr(
                  'At ${formatClock(time.hour, time.minute)}, when cards wait',
                  'Pukul ${formatClock(time.hour, time.minute)}, saat ada '
                      'kartu yang menunggu',
                ),
          onTap: () => _pickTime(time),
          keepsTrailing: true,
          trailing: Switch(
            key: const Key('cards_remind_switch'),
            value: time != null,
            onChanged: (isOn) => isOn ? _pickTime(time) : _setReminder(null),
          ),
        ),
      ],
    );
  }
}
