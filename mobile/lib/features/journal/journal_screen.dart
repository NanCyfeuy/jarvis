import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/journal_models.dart';
import '../../core/theme.dart';
import '../../core/utils/moods.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/failure_card.dart';
import '../../shared/widgets/list_page.dart';
import '../../shared/widgets/month_grid.dart';
import '../notes/notes_controller.dart' show describeError;
import 'journal_controller.dart';
import 'journal_labels.dart';

const _maxTextLength = 10000;
const _saveDelay = Duration(milliseconds: 800);

/// How each day was, one day at a time, and the month at a glance.
class JournalScreen extends StatefulWidget {
  const JournalScreen({
    super.key,
    required this.controller,
    this.day,
    this.onSearch,
  });

  final JournalController controller;

  /// The day that is open at first. Null is today.
  final DateTime? day;
  final VoidCallback? onSearch;

  @override
  State<JournalScreen> createState() => _JournalScreenState();
}

class _JournalScreenState extends State<JournalScreen> {
  late final AppLifecycleListener _lifecycle;
  final TextEditingController _text = TextEditingController();
  Timer? _timer;

  /// Null until the server has told which day it is.
  late DateTime? _day = widget.day;
  JournalDay? _entry;
  int? _mood;

  /// What the server holds of the open day.
  int? _storedMood;
  String _storedText = '';
  Object? _openError;
  String? _problem;
  int _latestOpen = 0;

  /// One request after the other, so that the last word wins.
  Future<bool> _queue = Future.value(true);

  JournalController get _controller => widget.controller;

  bool get _isUnsaved =>
      _entry != null &&
      (_mood != _storedMood || _text.text.trimRight() != _storedText);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onInactive: _save);
    // Not while the page is built.
    Future.microtask(_start);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final day = widget.day;
    if (day == null) {
      await _controller.showMonth(_controller.today);
    } else {
      unawaited(_controller.showMonth(day));
    }
    if (mounted) {
      await _open(day ?? _controller.today);
    }
  }

  Future<void> _open(DateTime day) async {
    final number = ++_latestOpen;
    setState(() {
      _day = day;
      _entry = null;
      _openError = null;
      _problem = null;
    });
    try {
      final entry = await _controller.fetchDay(day);
      if (mounted && number == _latestOpen) {
        setState(() {
          _entry = entry;
          _mood = _storedMood = entry.mood;
          _storedText = entry.text;
          _text.text = entry.text;
        });
      }
    } catch (error) {
      if (mounted && number == _latestOpen) {
        setState(() => _openError = error);
      }
    }
  }

  /// Opens another day once this one is stored.
  Future<void> _select(DateTime day) async {
    if (day == _day && _openError == null) {
      return;
    }
    if (await _save() && mounted) {
      await _open(day);
    }
  }

  /// False when something could not be stored.
  Future<bool> _save() {
    _timer?.cancel();
    return _queue = _queue.then((_) => _saveNow());
  }

  Future<bool> _saveNow() async {
    final day = _day;
    if (day == null || !_isUnsaved) {
      return true;
    }
    final mood = _mood;
    final text = _text.text.trimRight();
    String? problem;
    try {
      await _controller.change(day, {
        if (mood != _storedMood) 'mood': mood,
        if (text != _storedText) 'text': text,
      });
      _storedMood = mood;
      _storedText = text;
    } catch (error) {
      problem = describeError(error);
    }
    if (mounted) {
      setState(() => _problem = problem);
    }
    return problem == null;
  }

  void _setMood(int mood) {
    // A second touch takes it back.
    setState(() => _mood = _mood == mood ? null : mood);
    _save();
  }

  void _typed(String _) {
    _timer?.cancel();
    _timer = Timer(_saveDelay, _save);
    setState(() {});
  }

  Future<void> _leave() async {
    final navigator = Navigator.of(context);
    if (!await _save()) {
      if (!mounted ||
          !await askFirst(
            context,
            title: tr('Not saved', 'Belum tersimpan'),
            text: _problem ?? '',
            action: tr('Discard changes', 'Buang perubahan'),
            isLoss: true,
          ) ||
          !mounted) {
        return;
      }
      setState(() => _entry = null);
    }
    if (mounted) {
      // Lets the page close once it is known that nothing waits.
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          navigator.pop();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_isUnsaved,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) {
        _leave();
      }
    },
    child: ListenableBuilder(
      listenable: _controller,
      builder: (context, _) => _build(context),
    ),
  );

  Widget _build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final data = _controller.data;
    final loadError = _controller.loadError;
    final openError = _openError;
    final day = _day;
    final onSearch = widget.onSearch;
    return ListPage(
      title: tr('Journal', 'Jurnal'),
      actions: [
        if (onSearch != null)
          IconButton(
            key: const Key('journal_search'),
            tooltip: tr('Search the journal', 'Cari jurnal'),
            onPressed: onSearch,
            icon: const Icon(LucideIcons.search, size: 22),
          ),
        const SizedBox(width: 4),
      ],
      children: [
        if (day != null)
          Semantics(
            header: true,
            child: Text(switch (daysBetween(day, _controller.today)) {
              0 => tr('How is today?', 'Bagaimana hari ini?'),
              1 => tr('How was yesterday?', 'Bagaimana kemarin?'),
              _ => tr(
                'How was ${formatDay(day, now: _controller.today)}?',
                'Bagaimana ${formatDay(day, now: _controller.today)}?',
              ),
            }, style: textTheme.titleLarge),
          ),
        if (openError != null)
          FailureCard(
            title: tr('This day could not be opened', 'Hari ini gagal dibuka'),
            message: describeError(openError),
            retryKey: const Key('journal_day_retry'),
            isRetrying: false,
            onRetry: () => _open(day!),
          )
        else if (_entry == null)
          const Padding(
            padding: EdgeInsets.all(48),
            child: Center(child: CircularProgressIndicator()),
          )
        else ...[
          _MoodRow(selected: _mood, onSelect: _setMood),
          _buildText(context, _entry!),
        ],
        if (loadError != null)
          FailureCard(
            title: tr(
              'The month could not be loaded',
              'Bulan ini gagal dimuat',
            ),
            message: loadError,
            retryKey: const Key('journal_retry'),
            isRetrying: _controller.isLoading,
            onRetry: _controller.load,
          ),
        if (data != null) EdgeToEdge(child: _buildMonth(context, data)),
        Text(
          tr(
            '$assistantName sends nothing of this to the AI, unless you ask about your '
                'journal in the chat.',
            'Isinya tidak dikirim ke AI, kecuali Anda menanyakan jurnal di '
                'chat.',
          ),
          style: textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _buildText(BuildContext context, JournalDay entry) {
    final textTheme = Theme.of(context).textTheme;
    final tokens = context.jarvis;
    final done = describeDone(entry.habitsDone, entry.tasksDone);
    final problem = _problem;
    return AppCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('journal_text'),
                controller: _text,
                minLines: 3,
                maxLines: null,
                maxLength: _maxTextLength,
                // The length matters only close to the limit.
                buildCounter:
                    (
                      _, {
                      required currentLength,
                      required isFocused,
                      required maxLength,
                    }) => currentLength < _maxTextLength - 500
                    ? null
                    : Text('$currentLength/$maxLength'),
                textCapitalization: TextCapitalization.sentences,
                style: textTheme.bodyLarge,
                onChanged: _typed,
                decoration: InputDecoration(
                  hintText: tr(
                    'A few words about the day',
                    'Tulis sedikit tentang harinya',
                  ),
                  filled: false,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                ),
              ),
              if (done != null)
                Row(
                  spacing: 8,
                  children: [
                    Icon(
                      LucideIcons.circleCheck,
                      size: 16,
                      color: tokens.semanticSuccess,
                    ),
                    Expanded(child: Text(done, style: textTheme.bodySmall)),
                  ],
                ),
              if (problem != null)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('Not saved. $problem', 'Belum tersimpan. $problem'),
                        style: textTheme.bodySmall?.copyWith(
                          color: tokens.semanticDanger,
                        ),
                      ),
                    ),
                    TextButton(
                      key: const Key('journal_save_retry'),
                      onPressed: _save,
                      child: Text(tr('Try again', 'Coba lagi')),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMonth(BuildContext context, JournalMonth data) {
    final month = _controller.month;
    final today = _controller.today;
    final isShown = data.month == month;
    final isLast = month.year == today.year && month.month == today.month;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PeriodBar(
            label: '${monthName(month.month)} ${month.year}',
            previousKey: const Key('journal_month_before'),
            previousLabel: tr('Month before', 'Bulan sebelumnya'),
            onPrevious: () =>
                _controller.showMonth(DateTime(month.year, month.month - 1)),
            nextKey: const Key('journal_month_after'),
            nextLabel: tr('Month after', 'Bulan berikutnya'),
            onNext: isLast
                ? null
                : () => _controller.showMonth(
                    DateTime(month.year, month.month + 1),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              !isShown
                  ? ''
                  : data.marks.isEmpty
                  ? tr('Nothing written yet', 'Belum ada yang ditulis')
                  : goodDays(data.goodDays),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: MonthGrid(
              month: month,
              cellOf: (day) => _DayCell(
                day: day,
                mark: isShown ? data.marks[day] : null,
                isToday: day == today,
                isSelected: day == _day,
                onTap: day.isAfter(today) ? null : () => _select(day),
              ),
            ),
          ),
          if (data.workoutsHelp)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Row(
                spacing: 12,
                children: [
                  Icon(
                    LucideIcons.dumbbell,
                    size: 20,
                    color: JarvisHue.violet.foreground(context),
                  ),
                  Expanded(
                    child: Text(
                      tr(
                        'Days with a workout end well more often',
                        'Hari olahraga lebih sering berakhir baik',
                      ),
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The five moods as faces with their names.
class _MoodRow extends StatelessWidget {
  const _MoodRow({required this.selected, required this.onSelect});

  final int? selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final mood in moods)
          Expanded(
            child: Semantics(
              button: true,
              selected: mood == selected,
              child: InkWell(
                key: Key('mood_$mood'),
                onTap: () => onSelect(mood),
                borderRadius: BorderRadius.circular(JarvisRadii.card),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    spacing: 7,
                    children: [
                      _MoodCircle(
                        mood: mood,
                        isSelected: mood == selected,
                        isPassedOver: selected != null && mood != selected,
                      ),
                      // Five names side by side.
                      MediaQuery.withClampedTextScaling(
                        maxScaleFactor: 1.15,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            moodLabel(mood),
                            style: mood == selected
                                ? textTheme.labelMedium?.copyWith(
                                    color: context.jarvis.textPrimary,
                                    fontWeight: FontWeight.w600,
                                  )
                                : textTheme.bodySmall,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _MoodCircle extends StatelessWidget {
  const _MoodCircle({
    required this.mood,
    required this.isSelected,
    required this.isPassedOver,
  });

  final int mood;
  final bool isSelected;

  /// Whether another mood was chosen.
  final bool isPassedOver;

  @override
  Widget build(BuildContext context) {
    final color = moodColor(context, mood);
    return Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isSelected
            ? Color.alphaBlend(
                color.withValues(alpha: 0.3),
                context.jarvis.bgSurface,
              )
            : context.jarvis.bgSurface,
        border: isSelected ? Border.all(color: color, width: 3) : null,
      ),
      alignment: Alignment.center,
      child: Opacity(
        opacity: isPassedOver ? 0.45 : 1,
        child: _MoodFace(mood, size: 24),
      ),
    );
  }
}

class _MoodFace extends StatelessWidget {
  const _MoodFace(this.mood, {required this.size});

  final int mood;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Text(
      moodEmoji(mood),
      textScaler: TextScaler.noScaling,
      style: Theme.of(
        context,
      ).textTheme.bodyMedium?.copyWith(fontSize: size, height: 1.2),
    ),
  );
}

/// A day in the colour of its mood, with its face.
class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.mark,
    required this.isToday,
    required this.isSelected,
    required this.onTap,
  });

  final DateTime day;
  final JournalMark? mark;
  final bool isToday;
  final bool isSelected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final mood = mark?.mood;
    final color = mood == null ? null : moodColor(context, mood);
    final hasText = mark?.hasText ?? false;
    return Semantics(
      button: onTap != null,
      selected: isSelected,
      label: [
        formatShortDay(day),
        if (mood != null) moodLabel(mood),
        if (hasText) tr('with a text', 'ada tulisannya'),
      ].join(', '),
      excludeSemantics: true,
      child: InkWell(
        key: Key('journal_${dateOnly(day)}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 44,
          margin: const EdgeInsets.all(2),
          padding: const EdgeInsets.symmetric(horizontal: 2),
          alignment: Alignment.center,
          foregroundDecoration: isToday && !isSelected
              ? BoxDecoration(
                  border: Border.all(color: tokens.brandAccent, width: 2),
                  borderRadius: BorderRadius.circular(10),
                )
              : null,
          decoration: BoxDecoration(
            color: isSelected
                ? tokens.brandAccent
                : color != null
                ? Color.alphaBlend(
                    color.withValues(alpha: 0.3),
                    tokens.bgSurface,
                  )
                : onTap == null
                ? null
                : tokens.bgSurface,
            borderRadius: BorderRadius.circular(10),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              children: [
                Text(
                  // A day with only a text has a dot in place of a face.
                  '${day.day}${mood == null && hasText ? '•' : ''}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: isSelected
                        ? tokens.brandOnAccent
                        : onTap == null
                        ? tokens.textSecondary
                        : tokens.textPrimary,
                    fontWeight: isToday ? FontWeight.w800 : FontWeight.w500,
                  ),
                ),
                if (mood != null) _MoodFace(mood, size: 15),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
