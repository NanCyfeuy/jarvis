import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/card_item.dart';
import '../../core/network/api_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../tasks/confirm_delete_dialog.dart';
import 'cards_controller.dart';

/// As much as the server takes for one side of a card.
const kMaxCardSide = 4000;

/// Adds cards to a deck, one after the other, or changes [card].
class CardFormScreen extends StatefulWidget {
  const CardFormScreen({
    super.key,
    required this.controller,
    required this.deckId,
    this.card,
  });

  final CardsController controller;
  final String deckId;
  final FlashCard? card;

  @override
  State<CardFormScreen> createState() => _CardFormScreenState();
}

class _CardFormScreenState extends State<CardFormScreen> {
  late final TextEditingController _question = TextEditingController(
    text: widget.card?.question,
  );
  late final TextEditingController _answer = TextEditingController(
    text: widget.card?.answer,
  );
  final FocusNode _questionFocus = FocusNode();
  String? _problem;
  bool _isSaving = false;
  int _added = 0;

  @override
  void dispose() {
    _question.dispose();
    _answer.dispose();
    _questionFocus.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() request) async {
    setState(() {
      _isSaving = true;
      _problem = null;
    });
    try {
      await request();
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) {
      setState(() => _isSaving = false);
    }
  }

  Future<void> _save() async {
    final text = (question: _question.text.trim(), answer: _answer.text.trim());
    if (text.question.isEmpty || text.answer.isEmpty) {
      setState(
        () => _problem = tr(
          'A card needs a question and an answer.',
          'Isi pertanyaan dan jawabannya.',
        ),
      );
      return;
    }
    final card = widget.card;
    await _run(() async {
      if (card != null) {
        await widget.controller.saveCard(card.id, text);
        if (mounted) {
          Navigator.of(context).pop();
        }
        return;
      }
      await widget.controller.addCards(widget.deckId, [text]);
      if (mounted) {
        // Ready for the next one.
        _question.clear();
        _answer.clear();
        _added++;
        _questionFocus.requestFocus();
      }
    });
  }

  Future<void> _remove(FlashCard card) async {
    final isSure = await confirmDelete(
      context,
      kind: tr('card', 'kartu'),
      name: card.question,
    );
    if (isSure && mounted) {
      await _run(() async {
        await widget.controller.removeCard(card.id);
        if (mounted) {
          Navigator.of(context).pop();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    return SubPage(
      title: card == null
          ? tr('New card', 'Kartu baru')
          : tr('Edit card', 'Ubah kartu'),
      actions: [
        if (card != null)
          IconButton(
            key: const Key('card_delete'),
            tooltip: tr('Delete', 'Hapus'),
            onPressed: () => _remove(card),
            icon: const Icon(LucideIcons.trash2, size: 22),
          ),
        const SizedBox(width: 4),
      ],
      button: MainButton(
        key: const Key('card_save'),
        label: card == null
            ? tr('Save and write the next', 'Simpan, lalu kartu berikutnya')
            : tr('Save', 'Simpan'),
        isBusy: _isSaving,
        onPressed: _save,
      ),
      children: [
        AppCard(
          title: tr('Question', 'Pertanyaan'),
          children: [
            CardField(
              key: const Key('card_question'),
              controller: _question,
              focusNode: _questionFocus,
              autofocus: card == null,
              maxLength: kMaxCardSide,
              maxLines: null,
              fontSize: 18,
            ),
          ],
        ),
        AppCard(
          title: tr('Answer', 'Jawaban'),
          children: [
            CardField(
              key: const Key('card_answer'),
              controller: _answer,
              maxLength: kMaxCardSide,
              maxLines: null,
            ),
          ],
        ),
        if (_problem case final problem?)
          Text(
            problem,
            key: const Key('card_problem'),
            style: TextStyle(color: context.jarvis.semanticDanger),
          )
        else if (_added > 0)
          Semantics(
            liveRegion: true,
            child: Text(
              tr('$_added stored', '$_added tersimpan'),
              key: const Key('card_added'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}
