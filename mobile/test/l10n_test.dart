import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/features/tasks/task_labels.dart';

void main() {
  tearDown(() => appLanguage.value = AppLanguage.en);

  test('texts and dates follow the chosen language', () {
    final day = DateTime(2026, 12, 26, 13, 5);
    expect(tr('Today', 'Hari ini'), 'Today');
    expect(formatLongDay(day), contains('December'));
    appLanguage.value = AppLanguage.id;
    expect(tr('Today', 'Hari ini'), 'Hari ini');
    expect(formatLongDay(day), 'Sabtu, 26 Desember');
    expect(formatTime(day), '13.05');
  });

  test('the app speaks Indonesian until another language is stored', () async {
    final storage = MemoryTokenStorage();
    await loadAppLanguage(storage);
    expect(appLanguage.value, AppLanguage.id);
    await storage.writeAppLanguage('en');
    await loadAppLanguage(storage);
    expect(appLanguage.value, AppLanguage.en);
  });

  test('a deadline is told by its distance', () {
    final now = DateTime(2026, 12, 26, 23, 50);
    String due(int days) =>
        formatDue(DateTime(2026, 12, 26 + days, 0, 5), now: now);
    expect(
      [-30, -3, -1, 0, 1, 7, 8, 400].map(due),
      [
        '26 Nov',
        '3 days ago',
        'Yesterday',
        'Today',
        'Tomorrow',
        '7 days left',
        '3 Jan',
        '30 Jan 2028',
      ],
    );
  });
}
