import '../../core/l10n.dart';
import '../../core/models/journal_models.dart';
import '../../core/network/server_page.dart';

class JournalController extends ServerPage<JournalMonth> {
  JournalController({required super.apiClient, super.clock});

  static const _path = '/api/v1/journal';

  /// The month that is shown. Null is that of today.
  DateTime? _month;

  DateTime get month => _month ?? DateTime(today.year, today.month);

  @override
  Future<JournalMonth> fetch() async => JournalMonth.fromJson(
    await apiClient.getJson(
          _path,
          queryParameters: {
            if (_month case final month?)
              'month': dateOnly(month).substring(0, 7),
          },
        )
        as Map<String, dynamic>,
  );

  @override
  DateTime dayOfUser(JournalMonth data) => data.today;

  Future<void> showMonth(DateTime month) {
    final isNow = month.year == today.year && month.month == today.month;
    _month = isNow ? null : DateTime(month.year, month.month);
    notifyListeners();
    return load();
  }

  /// Throws when that failed, as [change] does.
  Future<JournalDay> fetchDay(DateTime day) async => JournalDay.fromJson(
    await apiClient.getJson('$_path/${dateOnly(day)}') as Map<String, dynamic>,
  );

  /// Stores the mood, the text or both of a day. What is left out stays.
  Future<void> change(DateTime day, Map<String, dynamic> changes) async {
    await apiClient.patchJson('$_path/${dateOnly(day)}', body: changes);
    await load();
  }
}
