import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/card_item.dart';
import '../../core/network/api_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../tasks/tasks_format.dart';
import 'card_form_screen.dart';
import 'card_labels.dart';
import 'cards_controller.dart';

/// Cards that the AI model made from a note. The user corrects them and leaves
/// out what is not needed; before *Save* nothing is stored.
class SuggestedCardsScreen extends StatefulWidget {
  const SuggestedCardsScreen({
    super.key,
    required this.controller,
    required this.noteId,
    required this.noteName,
    required this.onOpenAiSettings,
    this.course,
  });

  final CardsController controller;
  final String noteId;
  final String noteName;
  final VoidCallback onOpenAiSettings;

  /// The course of the note.
  final String? course;

  @override
  State<SuggestedCardsScreen> createState() => _SuggestedCardsScreenState();
}

/// A card while it is corrected.
class _Draft {
  _Draft(CardText text)
    : question = TextEditingController(text: text.question),
      answer = TextEditingController(text: text.answer);

  final TextEditingController question;
  final TextEditingController answer;

  CardText get text =>
      (question: question.text.trim(), answer: answer.text.trim());

  void dispose() {
    question.dispose();
    answer.dispose();
  }
}

class _SuggestedCardsScreenState extends State<SuggestedCardsScreen> {
  List<_Draft>? _drafts;

  /// Those that were left out. Their fields may still be on the screen.
  final List<_Draft> _removed = [];
  ApiException? _error;
  String? _problem;
  bool _isSaving = false;

  /// The deck, or the name of a new one.
  CardDeck? _deck;
  late String _deckName = widget.course ?? widget.noteName;

  @override
  void initState() {
    super.initState();
    _suggest();
    _findDeck();
  }

  @override
  void dispose() {
    for (final draft in [...?_drafts, ..._removed]) {
      draft.dispose();
    }
    super.dispose();
  }

  /// A deck of the course, or one with the name of the note.
  Future<void> _findDeck() async {
    if (widget.controller.overview == null) {
      await widget.controller.load();
    }
    bool isSame(String? first, String? second) =>
        first != null && first.toLowerCase() == second?.toLowerCase();
    final decks = widget.controller.decks;
    final deck =
        decks.where((deck) => isSame(deck.name, _deckName)).firstOrNull ??
        decks.where((deck) => isSame(deck.course, widget.course)).firstOrNull;
    if (mounted && deck != null && _deck == null) {
      setState(() => _useDeck(deck));
    }
  }

  void _useDeck(CardDeck deck) {
    _deck = deck;
    _deckName = deck.name;
  }

  Future<void> _suggest() async {
    setState(() => _error = null);
    try {
      final cards = await widget.controller.suggest(widget.noteId);
      if (mounted) {
        setState(() => _drafts = [for (final card in cards) _Draft(card)]);
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() => _error = error);
      }
    }
  }

  Future<void> _pickDeck() async {
    final choice = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) =>
          _DeckSheet(decks: widget.controller.decks, selected: _deck),
    );
    if (choice != null && mounted) {
      setState(() {
        if (choice is CardDeck) {
          _useDeck(choice);
        } else {
          _deck = null;
          _deckName = '$choice';
        }
      });
    }
  }

  Future<void> _save(List<_Draft> drafts) async {
    final cards = [for (final draft in drafts) draft.text];
    if (cards.any((card) => card.question.isEmpty || card.answer.isEmpty)) {
      setState(
        () => _problem = tr(
          'One card has no question or no answer. Fill it in or leave it out.',
          'Ada kartu tanpa pertanyaan atau jawaban. Isi atau hapus dulu.',
        ),
      );
      return;
    }
    setState(() {
      _isSaving = true;
      _problem = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      // Kept for a second attempt, which must not make another deck.
      final deck = _deck ??= await widget.controller.saveDeck(
        name: _deckName,
        course: widget.course,
      );
      await widget.controller.addCards(deck.id, cards, noteId: widget.noteId);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr(
              '${countCards(cards.length)} in “${deck.name}”',
              '${countCards(cards.length)} masuk ke “${deck.name}”',
            ),
          ),
        ),
      );
      if (mounted) {
        Navigator.of(context).pop();
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _problem = error.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final drafts = _drafts;
    final error = _error;
    return Scaffold(
      appBar: SubPageBar(title: tr('Cards from a note', 'Kartu dari catatan')),
      body: SafeArea(
        top: false,
        child: error != null
            ? _buildError(error)
            : drafts == null
            ? _buildWait(context)
            : _buildDrafts(context, drafts),
      ),
    );
  }

  Widget _buildError(ApiException error) {
    final needsModel = error.code == 'LLM_NOT_CONFIGURED';
    return Padding(
      padding: const EdgeInsets.all(16),
      child: NoticeCard(
        icon: LucideIcons.circleAlert,
        hue: JarvisHue.red,
        title: tr('No cards were made', 'Kartu belum dibuat'),
        subtitle: error.message,
        action: needsModel
            ? tr('Set up', 'Atur')
            : tr('Try again', 'Coba lagi'),
        actionKey: const Key('suggested_retry'),
        onAction: needsModel
            ? () {
                Navigator.of(context).pop();
                widget.onOpenAiSettings();
              }
            : _suggest,
      ),
    );
  }

  Widget _buildWait(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 16,
        children: [
          const CircularProgressIndicator(),
          Text(
            tr(
              'Your AI model reads “${widget.noteName}”. Photos are not sent.',
              'Model AI Anda membaca “${widget.noteName}”. Foto tidak ikut '
                  'dikirim.',
            ),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    ),
  );

  Widget _buildDrafts(BuildContext context, List<_Draft> drafts) => Column(
    children: [
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          children: [
            Text(
              tr(
                'Check them first: the AI can be wrong. Nothing is stored yet.',
                'Periksa dulu, AI bisa keliru. Belum ada yang disimpan.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            AppCard(
              children: [
                ValueRow(
                  key: const Key('suggested_deck'),
                  icon: LucideIcons.layers,
                  label: tr('Deck', 'Dek'),
                  value: _deck == null
                      ? tr('$_deckName (new)', '$_deckName (baru)')
                      : _deckName,
                  onTap: _pickDeck,
                ),
              ],
            ),
            for (final (index, draft) in drafts.indexed)
              Padding(
                key: ObjectKey(draft),
                padding: const EdgeInsets.only(top: 16),
                child: _DraftCard(
                  index: index,
                  draft: draft,
                  onRemove: () => setState(() {
                    drafts.remove(draft);
                    _removed.add(draft);
                  }),
                ),
              ),
            if (drafts.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  tr('No card is left.', 'Tidak ada kartu yang tersisa.'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
      if (_problem case final problem?)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            problem,
            key: const Key('suggested_problem'),
            style: TextStyle(color: context.jarvis.semanticDanger),
          ),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: MainButton(
          key: const Key('suggested_save'),
          label: tr(
            'Save ${countCards(drafts.length)}',
            'Simpan ${countCards(drafts.length)}',
          ),
          isBusy: _isSaving,
          onPressed: drafts.isEmpty ? null : () => _save(drafts),
        ),
      ),
    ],
  );
}

class _DraftCard extends StatelessWidget {
  const _DraftCard({
    required this.index,
    required this.draft,
    required this.onRemove,
  });

  final int index;
  final _Draft draft;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => AppCard(
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: CardField(
                key: Key('suggested_question_$index'),
                controller: draft.question,
                hint: tr('Question', 'Pertanyaan'),
                maxLength: kMaxCardSide,
                maxLines: null,
              ),
            ),
          ),
          IconButton(
            key: Key('suggested_remove_$index'),
            tooltip: tr('Leave this card out', 'Hapus kartu ini'),
            onPressed: onRemove,
            icon: const Icon(LucideIcons.x, size: 18),
          ),
        ],
      ),
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: CardField(
          key: Key('suggested_answer_$index'),
          controller: draft.answer,
          hint: tr('Answer', 'Jawaban'),
          maxLength: kMaxCardSide,
          maxLines: null,
        ),
      ),
    ],
  );
}

/// Gives back a [CardDeck], or the name of a new one.
class _DeckSheet extends StatefulWidget {
  const _DeckSheet({required this.decks, required this.selected});

  final List<CardDeck> decks;
  final CardDeck? selected;

  @override
  State<_DeckSheet> createState() => _DeckSheetState();
}

class _DeckSheetState extends State<_DeckSheet> {
  final TextEditingController _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _useNew() {
    final name = _name.text.trim();
    if (name.isNotEmpty) {
      Navigator.of(context).pop(
        widget.decks
                .where((deck) => deck.name.toLowerCase() == name.toLowerCase())
                .firstOrNull ??
            name,
      );
    }
  }

  @override
  Widget build(BuildContext context) => TasksSheetBody(
    children: [
      Text(tr('Deck', 'Dek'), style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final deck in widget.decks)
            ChoicePill(
              key: Key('pick_deck_${deck.id}'),
              label: deck.name,
              isSelected: deck.id == widget.selected?.id,
              onTap: () => Navigator.of(context).pop(deck),
            ),
        ],
      ),
      const SizedBox(height: 12),
      TextField(
        key: const Key('pick_deck_new'),
        controller: _name,
        maxLength: 100,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(
          counterText: '',
          labelText: tr('New deck', 'Dek baru'),
          suffixIcon: IconButton(
            key: const Key('pick_deck_use'),
            tooltip: tr('Use', 'Pakai'),
            onPressed: _useNew,
            icon: const Icon(LucideIcons.check),
          ),
        ),
        onSubmitted: (_) => _useNew(),
      ),
    ],
  );
}
