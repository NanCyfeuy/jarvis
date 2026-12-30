import 'package:flutter/foundation.dart';

import '../../core/models/grade_models.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';

class GradesController extends ChangeNotifier {
  GradesController({required JarvisApiClient apiClient})
    : _apiClient = apiClient;

  static const _path = '/api/v1/grades';

  final JarvisApiClient _apiClient;

  Grades? _grades;
  bool _isSaving = false;
  String? _errorMessage;
  int _latestLoad = 0;
  bool _disposed = false;

  /// Null until the server answered once.
  Grades? get grades => _grades;
  bool get isSaving => _isSaving;
  String? get errorMessage => _errorMessage;

  /// Courses of all semesters, the latest semester first.
  List<CourseGrade> get courses => [
    for (final term in _grades?.terms ?? const <GradeTerm>[]) ...term.grades,
  ];

  CourseGrade? gradeById(String id) =>
      courses.where((grade) => grade.id == id).firstOrNull;

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> load() async {
    final loadNumber = ++_latestLoad;
    try {
      final decoded = await _apiClient.getJson(_path);
      final grades = Grades.fromJson(decoded as Map<String, dynamic>);
      if (loadNumber == _latestLoad) {
        _grades = grades;
        _errorMessage = null;
      }
    } catch (error) {
      if (loadNumber == _latestLoad) {
        _keepError(error);
      }
    }
    _notify();
  }

  void _keepError(Object error) {
    _errorMessage = error is ApiException ? error.message : error.toString();
  }

  /// Stores a new course, or the changes of the one with [id].
  Future<bool> save(Map<String, dynamic> fields, {String? id}) => _write(
    () => id == null
        ? _apiClient.postJson(_path, body: fields)
        : _apiClient.patchJson('$_path/$id', body: fields),
  );

  Future<bool> remove(String id) =>
      _write(() => _apiClient.delete('$_path/$id'));

  Future<bool> saveComponents(String id, List<GradeComponent> components) =>
      save({
        'components': [for (final item in components) item.toJson()],
      }, id: id);

  Future<bool> saveEarlier(Map<String, dynamic> fields, {String? id}) => _write(
    () => id == null
        ? _apiClient.postJson('$_path/earlier', body: fields)
        : _apiClient.putJson('$_path/earlier/$id', body: fields),
  );

  Future<bool> removeEarlier(String id) =>
      _write(() => _apiClient.delete('$_path/earlier/$id'));

  /// Null for [credits] stands for the courses without a letter.
  Future<bool> setTarget(double average, int? credits) => _write(
    () => _apiClient.putJson(
      '$_path/target',
      body: {'average': average, 'credits': credits},
    ),
  );

  Future<bool> removeTarget() =>
      _write(() => _apiClient.delete('$_path/target'));

  /// Null for the usual scale.
  Future<bool> setScale(List<ScaleLetter>? scale) => _write(
    () => _apiClient.putJson(
      '$_path/scale',
      body: {
        'scale': scale == null
            ? null
            : [for (final item in scale) item.toJson()],
      },
    ),
  );

  /// False with [errorMessage] when that failed.
  Future<bool> _write(Future<void> Function() request) async {
    if (_isSaving) {
      return false;
    }
    _isSaving = true;
    _errorMessage = null;
    _notify();
    try {
      await request();
      await load();
      return true;
    } catch (error) {
      _keepError(error);
      return false;
    } finally {
      _isSaving = false;
      _notify();
    }
  }
}
