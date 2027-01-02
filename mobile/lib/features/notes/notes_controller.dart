import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/models/note_item.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/vision/vision_image_picker.dart';
import '../tasks/task_labels.dart';

String describeError(Object error) =>
    error is ApiException ? error.message : error.toString();

class NotesController extends ChangeNotifier {
  NotesController({required JarvisApiClient apiClient})
    : _apiClient = apiClient;

  static const _path = '/api/v1/notes';
  static const _listLimit = 500;
  static const _keptPhotos = 24;

  final JarvisApiClient _apiClient;
  final Map<String, Future<Uint8List>> _photos = {};

  List<NoteItem> _notes = const [];
  List<NoteItem> _archived = const [];
  bool _showsArchive = false;
  int _total = 0;
  bool _hasLoaded = false;
  bool _isLoading = false;
  String? _errorMessage;
  int _latestLoad = 0;
  bool _disposed = false;

  /// Whether ticked lines stay where they are instead of in a group below.
  Future<bool> keepsTickedInPlace() =>
      _apiClient.storage.readKeepTickedInPlace();

  Future<void> setKeepsTickedInPlace(bool keeps) =>
      _apiClient.storage.writeKeepTickedInPlace(keeps);

  /// Pinned ones first, then the latest changed.
  List<NoteItem> get notes => _notes;

  /// The archive, which is read only while it is shown.
  List<NoteItem> get archived => _archived;
  bool get showsArchive => _showsArchive;

  set showsArchive(bool shows) {
    if (shows != _showsArchive) {
      _showsArchive = shows;
      _archived = const [];
      _hasLoaded = _hasLoaded && !shows;
      _notify();
    }
  }

  /// All that there are, also those that the list leaves out.
  int get total => _total;
  bool get hasLoaded => _hasLoaded;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  List<String> get courses =>
      distinctCourses(_notes.map((note) => note.course ?? ''));

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _photos.clear();
    super.dispose();
  }

  Future<void> load() async {
    final loadNumber = ++_latestLoad;
    _isLoading = true;
    _notify();
    try {
      final decoded = await _apiClient.getJson(
        _path,
        queryParameters: const {'limit': '$_listLimit'},
      );
      final shelved = _showsArchive
          ? await _apiClient.getJson(
              _path,
              queryParameters: const {
                'limit': '$_listLimit',
                'archived': 'true',
              },
            )
          : null;
      if (loadNumber != _latestLoad) {
        return;
      }
      _notes = _items(decoded);
      if (shelved != null) {
        _archived = _items(shelved);
      }
      final total = (decoded as Map)['total'];
      _total = total is int ? total : _notes.length;
      _errorMessage = null;
    } catch (error) {
      if (loadNumber == _latestLoad) {
        _errorMessage = describeError(error);
      }
    } finally {
      if (loadNumber == _latestLoad) {
        _isLoading = false;
        _hasLoaded = true;
        _notify();
      }
    }
  }

  static List<NoteItem> _items(dynamic decoded) {
    final items = decoded is Map ? decoded['items'] : null;
    if (items is! List) {
      throw const FormatException('Unexpected notes response');
    }
    return [
      for (final item in items.whereType<Map>())
        NoteItem.fromJson(item.cast<String, dynamic>()),
    ];
  }

  NoteItem _parse(dynamic decoded) {
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Unexpected note response');
    }
    return NoteItem.fromJson(decoded);
  }

  /// The note with its text. This and what follows throws when it fails.
  Future<NoteItem> fetch(String id) async =>
      _parse(await _apiClient.getJson('$_path/$id'));

  /// Stores a new note, or the changes of the one with [id]. The list shows
  /// them after [load].
  Future<NoteItem> save(Map<String, dynamic> fields, {String? id}) async {
    return _parse(
      id == null
          ? await _apiClient.postJson(_path, body: fields)
          : await _apiClient.patchJson('$_path/$id', body: fields),
    );
  }

  Future<void> remove(String id) async {
    await _apiClient.delete('$_path/$id');
    _notes = _notes.where((note) => note.id != id).toList();
    _archived = _archived.where((note) => note.id != id).toList();
    _notify();
  }

  Future<String> addPhoto(String noteId, PickedVisionImage picture) async {
    final decoded = await _apiClient.postJson(
      '$_path/$noteId/photos',
      body: {
        'image_base64': base64Encode(picture.bytes),
        'mime_type': picture.mimeType,
      },
      timeout: const Duration(seconds: 60),
    );
    final id = '${(decoded as Map)['id']}';
    _keepPhoto(id, Future.value(picture.bytes));
    return id;
  }

  Future<void> removePhoto(String noteId, String photoId) async {
    await _apiClient.delete('$_path/$noteId/photos/$photoId');
    _photos.remove(photoId);
  }

  /// The picture itself. The latest ones stay in memory.
  Future<Uint8List> photo(String noteId, String photoId) {
    final known = _photos.remove(photoId);
    final photo =
        known ??
        _apiClient.getBytes('$_path/$noteId/photos/$photoId').then((file) {
          return file.bytes;
        });
    if (known == null) {
      // One that failed is asked for again the next time.
      photo.then<void>((_) {}, onError: (_) => _photos.remove(photoId));
    }
    _keepPhoto(photoId, photo);
    return photo;
  }

  void _keepPhoto(String id, Future<Uint8List> photo) {
    _photos[id] = photo;
    if (_photos.length > _keptPhotos) {
      _photos.remove(_photos.keys.first);
    }
  }

  /// The main points of a note, written by the AI model of the user.
  Future<String> summarize(String id) async {
    final decoded = await _apiClient.postJson(
      '$_path/$id/summary',
      timeout: const Duration(seconds: 90),
    );
    return '${(decoded as Map)['summary'] ?? ''}'.trim();
  }
}
