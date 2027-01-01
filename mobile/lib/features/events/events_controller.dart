import 'package:flutter/foundation.dart';

import '../../core/models/event_item.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';

/// An event of the calendar of the phone that the form changes.
abstract interface class PhoneTarget {
  /// Whether the user has to say if only one time or all of them are meant.
  bool get isSeries;
  bool get canRepeat;
  bool get hasGuests;
  set onlyThis(bool value);
}

/// Changes the activities. The calendar and the page of today list them.
class EventsController extends ChangeNotifier {
  EventsController({required JarvisApiClient apiClient, this.onChanged})
    : _apiClient = apiClient;

  static const _path = '/api/v1/events';

  final JarvisApiClient _apiClient;

  /// After a change, which can also have moved a reminder.
  final VoidCallback? onChanged;

  /// Set when the form changes an event of the phone, not an activity.
  PhoneTarget? get phoneTarget => null;

  /// Whether the connected calendar is a link, which activities do not go to.
  bool Function()? hasReadOnlyLink;

  /// Leads to where the calendar of the phone is chosen instead.
  VoidCallback? onUsePhoneCalendar;

  bool _isSaving = false;
  String? _errorMessage;
  bool _isDisposed = false;

  bool get isSaving => _isSaving;

  /// Why the last change was not stored.
  String? get errorMessage => _errorMessage;

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  Future<EventItem> fetch(String id) async => EventItem.fromJson(
    await _apiClient.getJson('$_path/$id') as Map<String, dynamic>,
  );

  /// Stores a new activity, or the changes of the one with [id]. False with
  /// [errorMessage] when that failed.
  Future<bool> save(Map<String, dynamic> fields, {String? id}) => write(
    () => id == null
        ? _apiClient.postJson(_path, body: fields)
        : _apiClient.patchJson('$_path/$id', body: fields),
  );

  Future<bool> remove(String id) =>
      write(() => _apiClient.delete('$_path/$id'));

  @protected
  Future<bool> write(Future<void> Function() request) async {
    if (_isSaving) {
      return false;
    }
    _isSaving = true;
    _errorMessage = null;
    _notify();
    try {
      await request();
      onChanged?.call();
      return true;
    } catch (error) {
      _errorMessage = error is ApiException ? error.message : error.toString();
      return false;
    } finally {
      _isSaving = false;
      _notify();
    }
  }
}
