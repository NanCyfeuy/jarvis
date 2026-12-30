import 'package:flutter/services.dart';

const _channel = MethodChannel('jarvis/backup_folder');

/// A folder on the phone that the user chose.
typedef BackupFolder = ({String uri, String name});

/// The folder does not exist any more, or Android took the access back.
class BackupFolderGone implements Exception {
  const BackupFolderGone();
}

/// Reads and writes files in a folder that the user chose. Everything throws
/// [BackupFolderGone] or a [PlatformException] when it fails.
class BackupFolders {
  const BackupFolders();

  /// Null when the user cancelled. The app keeps the access until it is
  /// uninstalled or another folder is picked.
  Future<BackupFolder?> pick() async {
    final folder = await _channel.invokeMapMethod<String, String>('pick');
    return folder == null
        ? null
        : (uri: folder['folder']!, name: folder['name']!);
  }

  /// The names of the files in a folder.
  Future<Set<String>> list(String folder) async =>
      (await _call<List<Object?>>('list', folder))!.cast<String>().toSet();

  Future<Uint8List> read(String folder, String name) async =>
      (await _call<Uint8List>('read', folder, {'name': name}))!;

  /// Returns the name of the new file, which is [name] unless it was taken.
  Future<String> write(String folder, String name, Uint8List bytes) async =>
      (await _call<String>('write', folder, {'name': name, 'bytes': bytes}))!;

  /// Does nothing when there is no such file.
  Future<void> delete(String folder, String name) =>
      _call<void>('delete', folder, {'name': name});

  Future<T?> _call<T>(
    String method,
    String folder, [
    Map<String, Object> arguments = const {},
  ]) async {
    try {
      return await _channel.invokeMethod<T>(method, {
        'folder': folder,
        ...arguments,
      });
    } on PlatformException catch (e) {
      if (e.code == 'NO_FOLDER') {
        throw const BackupFolderGone();
      }
      rethrow;
    }
  }
}
