import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/card_item.dart';
import '../../core/network/api_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../tasks/confirm_delete_dialog.dart';
import '../tasks/task_labels.dart';
import 'card_form_screen.dart';
import 'card_labels.dart';
import 'cards_controller.dart';
import 'deck_form_screen.dart';
import 'review_screen.dart';

/// The cards of one deck.
class DeckScreen extends StatefulWidget {
  const DeckScreen({
    super.key,
    required this.controller,
    required this.courses,
    required this.deck,
  });

  final CardsController controller;
  final List<String> Function() courses;
  final CardDeck deck;

  @override
  State<DeckScreen> createState() => _DeckScreenState();
}

class _DeckScreenState extends State<DeckScreen> {
  late CardDeck _deck = widget.deck;
  List<FlashCard>? _cards;
  String? _error;

  CardsController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final cards = await _controller.fetchCards(_deck.id);
      if (mounted) {
        setState(() {
          _cards = cards;
          _error = null;
        });
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
      }
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => page));
    await _load();
  }

  Future<void> _openCard(FlashCard? card) => _open(
    CardFormScreen(controller: _controller, deckId: _deck.id, card: card),
  );

  Future<void> _edit() async {
    final deck = await Navigator.of(context).push(
      MaterialPageRoute<CardDeck>(
        builder: (_) => DeckFormScreen(
          controller: _controller,
          courses: widget.courses,
          deck: _deck,
        ),
      ),
    );
    if (deck != null && mounted) {
      setState(() => _deck = deck);
    }
  }

  Future<void> _remove() async {
    final messenger = ScaffoldMessenger.of(context);
    final isSure = await confirmDelete(
      context,
      kind: tr('deck', 'dek'),
      name: '${_deck.name} · ${countCards(_cards?.length ?? _deck.cards)}',
    );
    if (!isSure || !mounted) {
      return;
    }
    try {
      await _controller.removeDeck(_deck.id);
      if (mounted) {
        Navigator.of(context).pop();
      }
    } on ApiException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  @override
  Widget build(BuildContext context) => AddButtonScope(
    page: 0,
    builder: (context, isShown) => Scaffold(
      appBar: SubPageBar(
        title: _deck.name,
        actions: [
          IconButton(
            key: const Key('deck_edit'),
            tooltip: tr('Edit deck', 'Ubah dek'),
            onPressed: _edit,
            icon: const Icon(LucideIcons.pencil, size: 20),
          ),
          IconButton(
            key: const Key('deck_delete'),
            tooltip: tr('Delete deck', 'Hapus dek'),
            onPressed: _remove,
            icon: const Icon(LucideIcons.trash2, size: 20),
          ),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: AddButton(
        key: const Key('cards_add'),
        isShown: isShown,
        tooltip: tr('New card', 'Kartu baru'),
        onPressed: () => _openCard(null),
      ),
      body: SafeArea(top: false, child: _buildCards(context)),
    ),
  );

  Widget _buildCards(BuildContext context) {
    final cards = _cards;
    final error = _error;
    final now = DateTime.now();
    if (cards == null && error == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final due = (cards ?? const <FlashCard>[])
        .where((card) => daysBetween(now, card.dueAt) <= 0)
        .length;
    return ListView.builder(
      padding: const EdgeInsets.only(top: 8, bottom: 96),
      itemCount: (cards?.length ?? 0) + 1,
      itemBuilder: (context, index) {
        if (index > 0) {
          final card = cards![index - 1];
          return AppRow(
            key: Key('card_${card.id}'),
            minHeight: 64,
            title: card.question,
            subtitle: card.answer,
            trailing: MutedText(cardDueLabel(card, now)),
            onTap: () => _openCard(card),
          );
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              if (_deck.course case final course?)
                HueTag(course, courseHue(course)),
              if (error != null)
                NoticeCard(
                  icon: LucideIcons.circleAlert,
                  hue: JarvisHue.red,
                  title: tr('Something went wrong', 'Ada yang gagal'),
                  subtitle: error,
                  action: tr('Try again', 'Coba lagi'),
                  actionKey: const Key('deck_retry'),
                  onAction: _load,
                )
              else if (cards!.isEmpty)
                Text(
                  tr(
                    'This deck has no cards yet. Write the first one with the '
                        'button below.',
                    'Dek ini belum punya kartu. Tulis yang pertama dengan '
                        'tombol di bawah.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                )
              else if (due > 0)
                MainButton(
                  key: const Key('deck_review'),
                  label: tr(
                    'Review ${countCards(due)}',
                    'Ulangi ${countCards(due)}',
                  ),
                  onPressed: () =>
                      _open(ReviewScreen(controller: _controller, deck: _deck)),
                )
              else
                Text(
                  tr(
                    'Nothing to review today',
                    'Tidak ada yang perlu diulang hari ini',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        );
      },
    );
  }
}
