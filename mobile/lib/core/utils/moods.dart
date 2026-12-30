import '../l10n.dart';

/// The moods, the happiest first.
const moods = [5, 4, 3, 2, 1];

String moodLabel(int mood) => switch (mood) {
  5 => tr('Happy', 'Senang'),
  4 => tr('Good', 'Baik'),
  3 => tr('Okay', 'Biasa'),
  2 => tr('Tired', 'Lelah'),
  _ => tr('Hard', 'Berat'),
};
