import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/card_item.dart';
import '../../core/network/api_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../finance/finance_ui.dart' show QuietBar;
import 'card_labels.dart';
import 'cards_controller.dart';

/// Asks the cards that wait today, of one deck or of all.
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({super.key, required this.controller, this.deck});

  final CardsController controller;

  /// Null for all decks.
  final CardDeck? deck;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  CardReview? _review;
  bool _showsAnswer = false;

  /// The answer that is being stored.
  CardRating? _busy;
  String? _error;

  /// Why the last answer was not stored.
  String? _problem;
  int _answered = 0;

  /// The cards of today that need no more answers. One that was forgotten
  /// comes again, so it does not count yet.
  int _done = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    if (_answered > 0) {
      // The counts and the reminder follow what was answered.
      unawaited(widget.controller.load());
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final review = await widget.controller.fetchReview(widget.deck?.id);
      if (mounted) {
        setState(() {
          final before = _review;
          if (before != null && before.due > review.due) {
            _done += before.due - review.due;
          }
          _review = review;
          _showsAnswer = false;
        });
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
      }
    }
  }

  Future<void> _answer(CardReview review, CardRating rating) async {
    if (_busy != null) {
      return;
    }
    setState(() {
      _busy = rating;
      _problem = null;
    });
    try {
      await widget.controller.answer(
        review.next!.card,
        rating,
        askedAt: review.askedAt,
      );
      _answered++;
      if (mounted) {
        await _load();
      }
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) {
      setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final review = _review;
    final error = _error;
    final total = _done + (review?.due ?? 0);
    return Scaffold(
      appBar: SubPageBar(
        title: widget.deck?.name ?? tr('Flash cards', 'Kartu hafalan'),
        actions: [
          if (total > 0)
            Container(
              padding: const EdgeInsets.only(right: 16),
              // Beside the title there is not more room for large text.
              constraints: const BoxConstraints(maxWidth: 160),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: MutedText(
                  tr('$_done of $total', '$_done dari $total'),
                  key: const Key('review_progress'),
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: error != null
            ? Padding(
                padding: const EdgeInsets.all(16),
                child: NoticeCard(
                  icon: LucideIcons.circleAlert,
                  hue: JarvisHue.red,
                  title: tr('Something went wrong', 'Ada yang gagal'),
                  subtitle: error,
                  action: tr('Try again', 'Coba lagi'),
                  actionKey: const Key('review_retry'),
                  onAction: _load,
                ),
              )
            : review == null
            ? const Center(child: CircularProgressIndicator())
            : review.next == null
            ? _buildEnd(context)
            : _buildCard(context, review, review.next!, _done / total),
      ),
    );
  }

  Widget _buildEnd(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          key: const Key('review_end'),
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            const IconBubble(LucideIcons.check, JarvisHue.green, size: 64),
            Text(
              tr('Done for today', 'Selesai untuk hari ini'),
              textAlign: TextAlign.center,
              style: textTheme.headlineSmall,
            ),
            Text(
              _done == 0
                  ? tr(
                      'No card waits for a review.',
                      'Tidak ada kartu yang menunggu diulang.',
                    )
                  : tr(
                      '${countCards(_done)} reviewed. Each comes back when it '
                          'is time.',
                      '${countCards(_done)} sudah diulang. Masing-masing '
                          'kembali pada waktunya.',
                    ),
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium,
            ),
            const SizedBox(height: 4),
            MainButton(
              key: const Key('review_close'),
              label: tr('Back', 'Kembali'),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCard(
    BuildContext context,
    CardReview review,
    ReviewCard next,
    double progress,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: QuietBar(part: progress, height: 5),
      ),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _Face(
            // Another card starts at its top.
            key: ValueKey('${next.card.id}:${next.card.reviews}'),
            next: next,
            showsAnswer: _showsAnswer,
            onShow: () => setState(() => _showsAnswer = true),
          ),
        ),
      ),
      if (_showsAnswer) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
          child: Text(
            _problem ?? tr('How well did you know it?', 'Seberapa ingat?'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: _problem == null ? null : context.jarvis.semanticDanger,
            ),
          ),
        ),
        _buildAnswers(context, review, next),
      ] else
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: MainButton(
            key: const Key('review_show'),
            label: tr('Show the answer', 'Lihat jawaban'),
            onPressed: () => setState(() => _showsAnswer = true),
          ),
        ),
      const SizedBox(height: 16),
    ],
  );

  Widget _buildAnswers(
    BuildContext context,
    CardReview review,
    ReviewCard next,
  ) {
    final buttons = [
      for (final answer in next.answers)
        Expanded(
          child: _AnswerButton(
            key: Key('review_${answer.rating.name}'),
            answer: answer,
            isBusy: _busy == answer.rating,
            onPressed: () => _answer(review, answer.rating),
          ),
        ),
    ];
    // Large text gets two lines of two.
    final inLine = MediaQuery.textScalerOf(context).scale(10) > 13 ? 2 : 4;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        spacing: 8,
        children: [
          for (var i = 0; i < buttons.length; i += inLine)
            Row(spacing: 8, children: buttons.skip(i).take(inLine).toList()),
        ],
      ),
    );
  }
}

/// The question, and the answer once it is wanted.
class _Face extends StatelessWidget {
  const _Face({
    super.key,
    required this.next,
    required this.showsAnswer,
    required this.onShow,
  });

  final ReviewCard next;
  final bool showsAnswer;
  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final tokens = context.jarvis;
    final note = next.note;
    // With large text the question needs the whole card.
    final isLarge = MediaQuery.textScalerOf(context).scale(10) > 13;
    final source = note == null
        ? null
        : Padding(
            padding: EdgeInsets.fromLTRB(
              isLarge ? 0 : 24,
              isLarge ? 24 : 0,
              isLarge ? 0 : 24,
              20,
            ),
            child: Row(
              spacing: 8,
              children: [
                Icon(
                  LucideIcons.notebookPen,
                  size: 16,
                  color: tokens.textSecondary,
                ),
                Expanded(
                  child: Text(
                    tr('From the note “$note”', 'Dari catatan “$note”'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          );
    return Material(
      color: tokens.bgSurface,
      borderRadius: BorderRadius.circular(JarvisRadii.sheet),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: showsAnswer ? null : onShow,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Question', 'Pertanyaan'),
                      style: textTheme.bodySmall,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      next.card.question,
                      key: const Key('review_question'),
                      style: textTheme.headlineSmall?.copyWith(height: 1.35),
                    ),
                    if (showsAnswer) ...[
                      const Divider(height: 48),
                      Text(tr('Answer', 'Jawaban'), style: textTheme.bodySmall),
                      const SizedBox(height: 10),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          next.card.answer,
                          key: const Key('review_answer'),
                          style: textTheme.bodyLarge?.copyWith(
                            fontSize: 17,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                    if (isLarge) ?source,
                  ],
                ),
              ),
            ),
            if (!isLarge) ?source,
          ],
        ),
      ),
    );
  }
}

/// How well the card was known, over the time until it is asked again.
class _AnswerButton extends StatelessWidget {
  const _AnswerButton({
    super.key,
    required this.answer,
    required this.isBusy,
    required this.onPressed,
  });

  final CardAnswer answer;
  final bool isBusy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      child: Material(
        color: context.jarvis.bgSurfaceRaised,
        borderRadius: BorderRadius.circular(JarvisRadii.button),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 60),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: isBusy
                  ? const Center(
                      child: SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                    )
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: 2,
                      children: [
                        for (final (text, style) in [
                          (
                            ratingName(answer.rating),
                            textTheme.titleSmall?.copyWith(
                              color: ratingHue(
                                answer.rating,
                              ).foreground(context),
                            ),
                          ),
                          (
                            formatInterval(answer.interval),
                            textTheme.bodySmall,
                          ),
                        ])
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(text, style: style),
                          ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
