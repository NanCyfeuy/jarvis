import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

const _stamp = '2026-12-01T08:00:00Z';

/// Keeps tasks and reminders the way the real server does.
class TaskServer {
  final List<Map<String, dynamic>> tasks = [];
  final List<Map<String, dynamic>> reminders = [];
  final List<(String, String, Map<String, dynamic>)> writes = [];
  final List<Uri> listCalls = [];
  int? totalTasks;
  bool failWrites = false;

  /// Holds back the answer to a write until it is completed.
  Completer<void>? gate;
  int _next = 1;

  Map<String, dynamic> addTask(String id, Map<String, dynamic> fields) {
    final row = <String, dynamic>{
      'id': id,
      'user_id': 'u-1',
      'title': id,
      'description': null,
      'status': 'todo',
      'priority': 'medium',
      'due_at': null,
      'project_tag': null,
      'parent_task_id': null,
      'created_at': _stamp,
      'updated_at': _stamp,
      ...fields,
    };
    tasks.add(row);
    return row;
  }

  Map<String, dynamic> addReminder(String id, Map<String, dynamic> fields) {
    final row = <String, dynamic>{
      'id': id,
      'user_id': 'u-1',
      'task_id': null,
      'title': id,
      'remind_at': '2099-12-06T10:00:00Z',
      'status': 'scheduled',
      'recurrence_rule': null,
      'created_at': _stamp,
      'updated_at': _stamp,
      ...fields,
    };
    reminders.add(row);
    return row;
  }

  Iterable<Map<String, dynamic>> writesOf(String method, String path) =>
      writes.where((w) => w.$1 == method && w.$2 == path).map((w) => w.$3);

  http.Response _json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  Future<http.Response> handle(http.Request request) async {
    final segments = request.url.pathSegments.skip(2).toList();
    final kind = segments.first;
    final rows = kind == 'tasks' ? tasks : reminders;
    if (request.method == 'GET' && segments.length == 1) {
      listCalls.add(request.url);
      final total = kind == 'tasks' ? totalTasks ?? rows.length : rows.length;
      return _json({'items': rows, 'total': total});
    }
    final body = request.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(request.body) as Map<String, dynamic>;
    if (request.method != 'GET') {
      writes.add((request.method, request.url.path, body));
      await gate?.future;
      if (failWrites) {
        return _json({
          'error': {'code': 'SERVER_BUSY', 'message': 'Server is busy'},
        }, 503);
      }
    }
    if (request.method == 'POST') {
      final id = 'new-${_next++}';
      return _json(
        kind == 'tasks' ? addTask(id, body) : addReminder(id, body),
        201,
      );
    }
    final id = segments[1];
    final row = rows.firstWhere((r) => r['id'] == id);
    if (request.method == 'DELETE') {
      rows.remove(row);
      if (request.url.queryParameters['with_steps'] == 'true') {
        tasks.removeWhere((t) => t['parent_task_id'] == id);
      }
      return http.Response('', 204);
    }
    if (request.method == 'PATCH') {
      row.addAll(body);
      return _json(row);
    }
    return _json({
      ...row,
      'subtasks': tasks.where((t) => t['parent_task_id'] == id).toList(),
      'reminders': reminders.where((r) => r['task_id'] == id).toList(),
    });
  }
}
