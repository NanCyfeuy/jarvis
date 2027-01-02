import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/models/note_item.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/vision/vision_image_picker.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/notes/note_colors.dart';
import 'package:jarvis_mobile/features/notes/note_marks.dart';
import 'package:jarvis_mobile/features/notes/note_screen.dart';
import 'package:jarvis_mobile/features/notes/note_text.dart';
import 'package:jarvis_mobile/features/notes/notes_controller.dart';
import 'package:jarvis_mobile/features/notes/notes_screen.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';
import 'package:jarvis_mobile/features/tasks/tasks_controller.dart';
import 'package:jarvis_mobile/shared/widgets/action_cards.dart';

import 'support/fake_server.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9'
  'awAAAABJRU5ErkJggg==',
);

/// Keeps notes the way the real server does.
class NoteServer {
  final Map<String, Map<String, dynamic>> notes = {};
  final List<Map<String, dynamic>> reminders = [];
  final List<(String, Map<String, dynamic>?)> writes = [];

  /// Answers to these calls, as status and code.
  final Map<String, (int, String)> failures = {};
  Completer<void>? gate;
  int _next = 1;

  Map<String, dynamic> add(
    String id, {
    String title = '',
    String body = '',
    String? course,
    bool pinned = false,
    List<String> photos = const [],
  }) => notes[id] = {
    'id': id,
    'title': title,
    'body': body,
    'course': course,
    'is_pinned': pinned,
    'photo_ids': [...photos],
    'created_at': '2026-12-28T04:00:00Z',
    'updated_at': '2026-12-28T04:00:00Z',
  };

  Map<String, dynamic> _shown(Map<String, dynamic> note) {
    final ticks = splitNote(
      '${note['body']}',
    ).where((part) => part.kind.isTick);
    final title = '${note['title']}';
    return {
      ...note,
      'name': title.isEmpty ? '${note['body']}'.split('\n').first : title,
      'preview': note['body'],
      'ticks_done': ticks.where((part) => part.kind == NoteLine.done).length,
      'ticks_total': ticks.length,
    };
  }

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path.replaceFirst('/api/v1', '');
    final parts = path.split('/').skip(1).toList();
    http.Response json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
    final body = request.body.isEmpty
        ? null
        : jsonDecode(request.body) as Map<String, dynamic>;
    final call = '${request.method} $path';
    if (request.method != 'GET') {
      writes.add((call, body));
      await gate?.future;
    }
    if (failures[call] case (final status, final code)) {
      return json({
        'error': {'code': code, 'message': code, 'details': {}},
      }, status);
    }
    if (parts.first == 'reminders') {
      if (request.method == 'POST') {
        final reminder = {
          'id': 'r${_next++}',
          'status': 'scheduled',
          'next_occurrences': [body!['remind_at']],
          ...body,
        };
        reminders.add(reminder);
        return json(reminder, 201);
      }
      return json({'items': reminders, 'total': reminders.length});
    }
    if (parts.first == 'grades') {
      return json(
        gradesJson(grades: [gradeJson('g', 'Machine Learning', letter: 'A')]),
      );
    }
    if (parts.first != 'notes') {
      return json({'items': <Object>[], 'total': 0});
    }
    if (parts.length == 1) {
      if (request.method == 'POST') {
        final id = 'new${_next++}';
        return json(_shown(add(id)..addAll(body!)), 201);
      }
      final archived = request.url.queryParameters['archived'] == 'true';
      final listed = [
        for (final note in notes.values)
          if ((note['is_archived'] == true) == archived)
            {..._shown(note)}..remove('body'),
      ];
      return json({'items': listed, 'total': listed.length});
    }
    final note = notes[parts[1]];
    if (note == null) {
      return json({
        'error': {'code': 'NOTE_NOT_FOUND', 'message': 'gone', 'details': {}},
      }, 404);
    }
    final photos = note['photo_ids'] as List;
    switch ((request.method, parts.length)) {
      case ('GET', 4):
        return http.Response.bytes(_png, 200);
      case ('DELETE', 4):
        photos.remove(parts[3]);
        return http.Response('', 204);
      case ('POST', 3) when parts[2] == 'photos':
        final id = 'p${_next++}';
        photos.add(id);
        return json({'id': id}, 201);
      case ('POST', 3):
        return json({'summary': '• Short', 'provider': 'x', 'model_name': 'y'});
      case ('DELETE', 2):
        notes.remove(parts[1]);
        reminders.removeWhere((item) => item['note_id'] == parts[1]);
        return http.Response('', 204);
      case ('PATCH', 2):
        note.addAll(body!);
    }
    return json(_shown(note));
  }

  JarvisApiClient client() => JarvisApiClient(
    storage: MemoryTokenStorage(
      initialServerUrl: 'http://localhost:8000',
      initialAccessToken: 'a',
      initialRefreshToken: 'r',
    ),
    httpClient: MockClient(handle),
  );
}

class _Picker extends VisionImagePicker {
  _Picker([this.failure]);

  final String? failure;
  final List<VisionImageSource> asked = [];

  @override
  Future<PickedVisionImage?> pickImage(VisionImageSource source) async {
    asked.add(source);
    if (failure case final failure?) {
      throw VisionPickerException(failure);
    }
    return source == VisionImageSource.gallery
        ? null
        : PickedVisionImage(
            bytes: _png,
            mimeType: 'image/png',
            fileName: 'a.png',
          );
  }
}

void main() {
  late NoteServer server;
  late InMemoryReminderNotificationScheduler alarms;
  late NotesController notes;
  late TasksController tasks;
  late List<String> opened;

  setUp(() {
    server = NoteServer();
    alarms = InMemoryReminderNotificationScheduler();
    opened = [];
    notes = NotesController(apiClient: server.client());
    tasks = TasksController(
      apiClient: server.client(),
      notificationScheduler: alarms,
    );
    addTearDown(notes.dispose);
    addTearDown(tasks.dispose);
  });

  void setView(WidgetTester tester, Size size, double scale) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  /// A page with a button to the note, so that it can be left.
  Future<void> openNote(
    WidgetTester tester, {
    String? id,
    String? course,
    VisionImagePicker? picker,
    Size size = const Size(390, 844),
    double scale = 1,
  }) async {
    setView(tester, size, scale);
    await tasks.load();
    await notes.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        // A page below the note, which shows what the note says on leaving.
        home: Scaffold(
          body: Builder(
          builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => NoteScreen(
                    controller: notes,
                    tasksController: tasks,
                    courses: () => ['Ethics', ...tasks.courseChoices],
                    onOpenAiSettings: () => opened.add('ai'),
                    note: notes.notes.where((note) => note.id == id).firstOrNull,
                    course: course,
                    picker: picker ?? _Picker(),
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Finder key(String name) => find.byKey(Key(name));

  /// What a keyboard does for Enter: a new line in the field written in.
  void pressEnter(WidgetTester tester) {
    final value = tester
        .state<EditableTextState>(
          find.byWidgetPredicate(
            (widget) => widget is EditableText && widget.focusNode.hasFocus,
          ),
        )
        .textEditingValue;
    final at = value.selection.start < 0
        ? value.text.length
        : value.selection.start;
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: value.text.replaceRange(at, at, '\n'),
        selection: TextSelection.collapsed(offset: at + 1),
      ),
    );
  }

  void putCursor(WidgetTester tester, String name, int at) =>
      tester.widget<TextField>(key(name)).controller!.selection =
          TextSelection.collapsed(offset: at);

  Future<void> tap(WidgetTester tester, String name) async {
    await tester.ensureVisible(key(name));
    await tester.pumpAndSettle();
    await tester.tap(key(name));
    await tester.pumpAndSettle();
  }

  Future<void> tapDelete(WidgetTester tester) async {
    await tap(tester, 'note_menu');
    await tap(tester, 'note_delete');
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  String textOf(WidgetTester tester, String name) =>
      tester.widget<TextField>(key(name)).controller!.text;

  Iterable<Map<String, dynamic>?> sent(String call) =>
      server.writes.where((write) => write.$1 == call).map((write) => write.$2);

  group('text', () {
    test('is split into lines to tick and the text between them', () {
      const body = 'a\n\nb\n- [ ] one\n- [x] two\n\nend\n# Part\nlast';
      expect(splitNote(body), [
        NotePart(text: 'a\n\nb', kind: NoteLine.text),
        NotePart(text: 'one', kind: NoteLine.open),
        NotePart(text: 'two', kind: NoteLine.done),
        NotePart(text: '\nend', kind: NoteLine.text),
        NotePart(text: 'Part', kind: NoteLine.heading),
        NotePart(text: 'last', kind: NoteLine.text),
      ]);
      expect(joinNote(splitNote(body)), body);
    });

    test('stays the same when nothing is changed', () {
      for (final body in [
        '',
        '\n',
        'a\n',
        '- [ ] ',
        '- [ ] a',
        'x\n\n\n- [x] a\n\n- [ ] b',
        '- not a tick\n-[ ] neither',
        '#no heading\n## nor this\n # nor this\n#',
        '# ',
        '# a\n# b\n\n- [ ] # c',
      ]) {
        expect(joinNote(splitNote(body)), body, reason: jsonEncode(body));
        expect(
          hasSigns(body),
          splitNote(body).any((part) => part.kind != NoteLine.text),
          reason: jsonEncode(body),
        );
      }
      expect(splitNote(''), [NotePart(text: '', kind: NoteLine.text)]);
      expect(joinNote(splitNote('* [X] a\n- [ ]')), '- [x] a\n- [ ] ');
    });

    test('gives each photo its line', () {
      const body = 'a\n![photo](p-1)\n![photo](Q2)\n\nb\n![photo](p3)';
      expect(splitNote(body), [
        NotePart(text: 'a', kind: NoteLine.text),
        NotePart(text: 'p-1', kind: NoteLine.photo),
        NotePart(text: 'Q2', kind: NoteLine.photo),
        NotePart(text: '\nb', kind: NoteLine.text),
        NotePart(text: 'p3', kind: NoteLine.photo),
      ]);
      expect(joinNote(splitNote(body)), body);
      for (final text in [
        'see ![photo](p)',
        '![photo](p) ',
        '![photo](a b)',
        '![photo]()',
      ]) {
        expect(splitNote(text), [NotePart(text: text, kind: NoteLine.text)]);
      }
      // A line of a photo that is gone or placed already is left out.
      expect(
        joinNote(
          splitNoteWithPhotos(
            'a\n![photo](gone)\nb\n![photo](p)\n![photo](p)',
            ['old', 'p'],
          ),
        ),
        'a\nb\n![photo](p)\n![photo](old)',
      );
    });

    test('has a name also without a title', () {
      appLanguage.value = AppLanguage.id;
      addTearDown(() => appLanguage.value = AppLanguage.en);
      expect(noteName(NoteItem.fromJson(const {'id': 'n'})), 'Tanpa judul');
      expect(noteCourse(null), 'Pribadi');
    });
  });

  group('list', () {
    Future<void> openList(
      WidgetTester tester, {
      Size size = const Size(390, 844),
      double scale = 1,
    }) async {
      setView(tester, size, scale);
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: NotesScreen(
            controller: notes,
            onOpenNote: (note, {course}) =>
                opened.add('${note?.id} for $course'),
            onSearch: () => opened.add('search'),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows the notes of all courses or of one', (tester) async {
      server
        ..add('a', title: 'Anova', course: 'Statistics', pinned: true)
        ..add('b', title: 'Joins', course: 'Databases')
        ..add('c', body: '- [x] Eggs\n- [ ] Milk');
      await openList(tester);
      expect(find.text('Anova'), findsOneWidget);
      expect(find.text('1 of 2 done'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Pinned')), findsOneWidget);

      await tap(tester, 'notes_filter_Databases');
      expect(find.text('Joins'), findsOneWidget);
      expect(find.text('Anova'), findsNothing);
      await tap(tester, 'notes_add');
      await tap(tester, 'notes_filter_null');
      expect(key('note_c'), findsOneWidget);
      expect(find.text('Joins'), findsNothing);
      await tap(tester, 'note_c');
      await tap(tester, 'notes_search');
      expect(opened, ['null for Databases', 'c for null', 'search']);
    });

    testWidgets('is empty, and says what went wrong', (tester) async {
      await openList(tester);
      expect(find.textContaining('Nothing written yet'), findsOneWidget);
      expect(key('notes_filter_all'), findsNothing);

      server.failures['GET /notes'] = (503, 'DOWN');
      await notes.load();
      await tester.pumpAndSettle();
      expect(find.text('DOWN'), findsOneWidget);
      server.failures.clear();
      server.add('a', title: 'Back');
      await tap(tester, 'notes_retry');
      expect(find.text('Back'), findsOneWidget);
    });

    testWidgets('fits a small screen with very large text', (tester) async {
      server
        ..add('a', title: 'Statistics of variance ' * 5, course: 'Course ' * 9)
        ..add('b', body: 'word ' * 90, photos: ['p']);
      await openList(tester, size: const Size(320, 640), scale: 2);
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(key('note_a')).width,
        greaterThan(280),
        reason: 'one column',
      );
    });

    testWidgets('builds many notes only as they are reached', (tester) async {
      for (var i = 0; i < 300; i++) {
        server.add('n$i', title: 'Note $i', photos: ['p$i']);
      }
      await openList(tester);
      expect(key('note_n0'), findsOneWidget);
      expect(key('note_n299'), findsNothing);
    });
  });

  group('writing', () {
    testWidgets('a new note is stored on its own and on leaving', (
      tester,
    ) async {
      await openNote(tester, course: 'Statistics');
      await tester.enterText(key('note_title'), 'Anova');
      expect(server.writes, isEmpty);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(sent('POST /notes'), [
        {'title': 'Anova', 'course': 'Statistics'},
      ]);

      await tester.enterText(key('note_part_0'), 'SST = SSB + SSW');
      await leave(tester);
      expect(find.text('open'), findsOneWidget);
      expect(sent('PATCH /notes/new1'), [
        {'body': 'SST = SSB + SSW'},
      ]);
      // The list has it, with what was written last.
      expect(notes.notes.single.preview, 'SST = SSB + SSW');
    });

    testWidgets('nothing is stored when nothing is written', (tester) async {
      server.add('a', title: 'A', body: '- [ ] x');
      await openNote(tester);
      await leave(tester);
      expect(find.text('open'), findsOneWidget);
      await openNote(tester, id: 'a');
      expect(textOf(tester, 'note_part_0'), 'x');
      await leave(tester);
      expect(server.writes, isEmpty);
    });

    testWidgets('a new note that was emptied again goes away', (tester) async {
      await openNote(tester);
      await tester.enterText(key('note_part_0'), 'oops');
      await tester.pump(const Duration(seconds: 2));
      await tester.enterText(key('note_part_0'), ' ');
      await leave(tester);
      expect(server.notes, isEmpty);
    });

    testWidgets('what is written is stored when the app goes away', (
      tester,
    ) async {
      server.add('a', title: 'A');
      await openNote(tester, id: 'a');
      await tester.enterText(key('note_part_0'), 'saved');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(server.notes['a']!['body'], 'saved');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
    });

    testWidgets('words written during a request come after it', (tester) async {
      await openNote(tester);
      server.gate = Completer<void>();
      await tester.enterText(key('note_title'), 'One');
      await tester.pump(const Duration(seconds: 2));
      await tester.enterText(key('note_title'), 'One two');
      await tester.pump(const Duration(seconds: 2));
      // The second request waits, or it would make a second note.
      expect(server.writes, hasLength(1));
      server.gate!.complete();
      await tester.pumpAndSettle();
      expect(server.writes.map((write) => write.$1), [
        'POST /notes',
        'PATCH /notes/new1',
      ]);
      expect(server.notes['new1']!['title'], 'One two');
    });

    testWidgets('a failure is shown and asks before words are lost', (
      tester,
    ) async {
      server.add('a', title: 'A');
      await openNote(tester, id: 'a');
      server.failures['PATCH /notes/a'] = (503, 'DOWN');
      await tester.enterText(key('note_title'), 'B');
      await leave(tester);
      expect(find.text('Not saved'), findsOneWidget);
      await tester.tap(find.text('Stay'));
      await tester.pumpAndSettle();
      expect(find.textContaining('DOWN'), findsOneWidget);

      server.failures.clear();
      await tap(tester, 'note_save_again');
      expect(find.textContaining('DOWN'), findsNothing);
      expect(server.notes['a']!['title'], 'B');

      server.failures['PATCH /notes/a'] = (503, 'DOWN');
      await tester.enterText(key('note_title'), 'C');
      await leave(tester);
      await tap(tester, 'note_leave');
      expect(find.text('open'), findsOneWidget);
      server.failures.clear();
      await tester.pumpAndSettle();
      expect(server.notes['a']!['title'], 'B');
    });

    testWidgets('a note that is too long is not sent', (tester) async {
      server.add('a', title: 'A');
      await openNote(tester, id: 'a');
      await tester.enterText(key('note_part_0'), 'word ' * 20001);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.textContaining('too long'), findsOneWidget);
      expect(server.writes, isEmpty);
      await tester.enterText(key('note_part_0'), 'short');
      await leave(tester);
      expect(server.notes['a']!['body'], 'short');
    });

    testWidgets('a note that is gone can not be opened', (tester) async {
      server.add('a', title: 'A');
      server.failures['GET /notes/a'] = (404, 'NOTE_NOT_FOUND');
      await openNote(tester, id: 'a');
      expect(find.text('NOTE_NOT_FOUND'), findsOneWidget);
      expect(key('note_menu'), findsNothing);
      server.failures.clear();
      await tap(tester, 'note_retry');
      expect(textOf(tester, 'note_title'), 'A');
    });

    testWidgets('pin and course are stored', (tester) async {
      server
        ..add('a', title: 'A')
        ..add('b', title: 'B', course: 'Statistics');
      await openNote(tester, id: 'a');
      await tap(tester, 'note_pin');
      await tap(tester, 'note_course');
      await tap(tester, 'course_Statistics');
      expect(find.text('Statistics'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(server.notes['a']!['is_pinned'], isTrue);
      expect(server.notes['a']!['course'], 'Statistics');
      await tap(tester, 'note_course');
      await tap(tester, 'course_none');
      await leave(tester);
      expect(server.notes['a']!['course'], isNull);
    });
  });

  group('lines to tick', () {
    testWidgets('are ticked, continued with Enter and removed', (tester) async {
      server.add('a', title: 'A', body: 'Buy\n- [ ] Eggs\n- [ ] Milk');
      await openNote(tester, id: 'a');
      await tap(tester, 'note_tick_1');

      await tester.showKeyboard(key('note_part_2'));
      pressEnter(tester);
      await tester.pumpAndSettle();
      await tester.enterText(key('note_part_3'), 'Bread');
      pressEnter(tester);
      await tester.pumpAndSettle();
      // Enter on an empty line ends the list.
      expect(key('note_tick_4'), findsOneWidget);
      pressEnter(tester);
      await tester.pumpAndSettle();
      expect(key('note_tick_4'), findsNothing);
      await tester.enterText(key('note_part_4'), 'Before noon');

      await tester.showKeyboard(key('note_part_2'));
      await tester.pumpAndSettle();
      await tap(tester, 'note_part_remove_2');
      await leave(tester);
      expect(
        server.notes['a']!['body'],
        'Buy\n- [x] Eggs\n- [ ] Bread\nBefore noon',
      );
    });

    testWidgets('Enter in the middle splits, and pasted lines become lines', (
      tester,
    ) async {
      server.add('a', title: 'A', body: '- [ ] Eggs Milk');
      await openNote(tester, id: 'a');
      await tester.showKeyboard(key('note_part_0'));
      tester.widget<TextField>(key('note_part_0')).controller!.selection =
          const TextSelection.collapsed(offset: 4);
      pressEnter(tester);
      await tester.pumpAndSettle();
      expect(textOf(tester, 'note_part_0'), 'Eggs');
      expect(textOf(tester, 'note_part_1'), 'Milk');
      await tester.enterText(key('note_part_1'), 'Milk\nRice\n\nSalt');
      await tester.pumpAndSettle();
      await leave(tester);
      expect(
        server.notes['a']!['body'],
        '- [ ] Eggs\n- [ ] Milk\n- [ ] Rice\n- [ ] Salt',
      );
    });

    testWidgets('are added from the bar, with text after them', (tester) async {
      await openNote(tester);
      await tester.enterText(key('note_title'), 'List');
      await tap(tester, 'note_add_tick');
      await tester.enterText(key('note_part_0'), 'One');
      await tap(tester, 'note_add_tick');
      await tester.enterText(key('note_part_1'), 'Two');
      await tester.tapAt(const Offset(200, 700));
      await tester.pumpAndSettle();
      await tester.enterText(key('note_part_2'), 'End');
      await leave(tester);
      expect(server.notes['new1']!['body'], '- [ ] One\n- [ ] Two\nEnd');
    });
  });

  group('parts', () {
    testWidgets('Backspace at the start joins a line to the one above', (
      tester,
    ) async {
      server.add('a', title: 'A', body: '- [ ] Eggs\n- [ ] \n- [ ] Milk\nend');
      await openNote(tester, id: 'a');
      Future<void> backspace(String name) async {
        await tester.showKeyboard(key(name));
        putCursor(tester, name, 0);
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.pumpAndSettle();
      }

      await backspace('note_part_1');
      expect(textOf(tester, 'note_part_1'), 'Milk');
      await backspace('note_part_1');
      expect(textOf(tester, 'note_part_0'), 'EggsMilk');
      final field = tester.widget<TextField>(key('note_part_0'));
      expect(field.controller!.selection.baseOffset, 4);
      expect(field.focusNode!.hasFocus, isTrue);
      await backspace('note_part_0');
      expect(key('note_tick_0'), findsNothing);
      await leave(tester);
      expect(server.notes['a']!['body'], 'EggsMilk\nend');
    });

    testWidgets('are dragged to another place', (tester) async {
      await notes.setKeepsTickedInPlace(true);
      server.add('a', title: 'A', body: '- [ ] One\n- [x] Two\n# Three\nfour');
      await openNote(tester, id: 'a');
      final drag = await tester.startGesture(
        tester.getCenter(key('note_part_move_0')),
      );
      await tester.pump(const Duration(milliseconds: 50));
      for (var step = 0; step < 5; step++) {
        await drag.moveBy(const Offset(0, 10));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await drag.up();
      await tester.pumpAndSettle();
      await leave(tester);
      expect(
        server.notes['a']!['body'],
        '- [x] Two\n- [ ] One\n# Three\nfour',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a removed line comes back, and the bar goes by itself', (
      tester,
    ) async {
      await notes.setKeepsTickedInPlace(true);
      server.add('a', title: 'A', body: '- [x] One\n- [ ] Two');
      await openNote(tester, id: 'a');
      await tester.showKeyboard(key('note_part_0'));
      await tester.pumpAndSettle();
      await tap(tester, 'note_part_remove_0');
      expect(textOf(tester, 'note_part_0'), 'Two');
      expect(
        tester.getBottomLeft(find.byType(SnackBar)).dy,
        greaterThan(tester.getCenter(find.text('Undo')).dy),
      );
      expect(
        tester.getCenter(find.text('Undo')).dy,
        lessThan(tester.getTopLeft(key('note_add_tick')).dy),
      );
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      expect(server.notes['a']!['body'], '- [x] One\n- [ ] Two');

      await tap(tester, 'note_part_remove_0');
      expect(find.text('Undo'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Undo'), findsNothing);
      await leave(tester);
    });

    testWidgets('selected text becomes lines to tick', (tester) async {
      server.add('a', title: 'A', body: 'intro\none\ntwo\nend');
      await openNote(tester, id: 'a');
      await tester.showKeyboard(key('note_part_0'));
      tester.widget<TextField>(key('note_part_0')).controller!.selection =
          const TextSelection(baseOffset: 7, extentOffset: 13);
      await tap(tester, 'note_add_tick');
      await leave(tester);
      expect(
        server.notes['a']!['body'],
        'intro\n- [ ] one\n- [ ] two\nend',
      );
    });

    testWidgets('letters typed right after Enter are kept, signs are not', (
      tester,
    ) async {
      server.add('a', title: 'A', body: '- [ ] One');
      await openNote(tester, id: 'a');
      await tester.enterText(key('note_part_0'), 'One\ntwo');
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(key('note_part_1')).focusNode!.hasFocus,
        isTrue,
      );
      await tester.enterText(key('note_part_1'), '- [x] two\n- [ ] three');
      await leave(tester);
      expect(
        server.notes['a']!['body'],
        '- [ ] One\n- [x] two\n- [ ] three',
      );
    });

    testWidgets('show what changed while the app was away', (tester) async {
      server.add('a', title: 'A', body: 'old');
      await openNote(tester, id: 'a');
      void go(AppLifecycleState state) =>
          tester.binding.handleAppLifecycleStateChanged(state);
      go(AppLifecycleState.inactive);
      server.notes['a']!['body'] = 'old\nnew';
      go(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(textOf(tester, 'note_part_0'), 'old\nnew');

      await tester.enterText(key('note_part_0'), 'mine');
      server.notes['a']!['body'] = 'other';
      go(AppLifecycleState.inactive);
      go(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(textOf(tester, 'note_part_0'), 'mine');
      await leave(tester);
      expect(server.notes['a']!['body'], 'mine');
    });
  });

  group('headings', () {
    testWidgets('are made of the line with the cursor and back', (
      tester,
    ) async {
      server.add('a', title: 'A', body: 'one\ntwo\nthree');
      await openNote(tester, id: 'a');
      await tester.showKeyboard(key('note_part_0'));
      tester.widget<TextField>(key('note_part_0')).controller!.selection =
          const TextSelection.collapsed(offset: 5);
      await tap(tester, 'note_heading');
      expect(textOf(tester, 'note_part_1'), 'two');
      expect(
        tester
            .widget<TextField>(key('note_part_1'))
            .controller!
            .selection
            .baseOffset,
        1,
      );
      expect(
        tester.getSemantics(key('note_part_1')),
        isSemantics(isHeader: true, isTextField: true),
      );
      await tester.pump(const Duration(seconds: 2));
      expect(server.notes['a']!['body'], 'one\n# two\nthree');

      await tap(tester, 'note_heading');
      await leave(tester);
      expect(server.notes['a']!['body'], 'one\ntwo\nthree');
    });

    testWidgets('are typed with their sign, and Enter goes on below', (
      tester,
    ) async {
      await openNote(tester);
      await tester.enterText(key('note_part_0'), 'Intro\n# ');
      await tester.pumpAndSettle();
      expect(textOf(tester, 'note_part_0'), 'Intro');
      await tester.enterText(key('note_part_1'), 'Asumsi');
      pressEnter(tester);
      await tester.pumpAndSettle();
      await tester.enterText(key('note_part_2'), 'Normal');
      await leave(tester);
      expect(server.notes['new1']!['body'], 'Intro\n# Asumsi\nNormal');
    });

    testWidgets('are added after a line to tick, pasted and removed', (
      tester,
    ) async {
      server.add('a', title: 'A', body: '- [ ] x');
      await openNote(tester, id: 'a');
      await tester.showKeyboard(key('note_part_0'));
      await tap(tester, 'note_heading');
      await tester.enterText(key('note_part_1'), 'Part\ntext\n- [x] y\n# End');
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      expect(
        server.notes['a']!['body'],
        '- [ ] x\n# Part\ntext\n- [x] y\n# End',
      );
      await tester.showKeyboard(key('note_part_4'));
      await tester.pumpAndSettle();
      await tap(tester, 'note_part_remove_4');
      await leave(tester);
      expect(server.notes['a']!['body'], '- [ ] x\n# Part\ntext\n- [x] y');
    });

    testWidgets('without words leave no new note', (tester) async {
      await openNote(tester);
      await tester.tap(key('note_part_0'));
      await tap(tester, 'note_heading');
      expect(find.text('Heading'), findsOneWidget);
      await leave(tester);
      expect(server.notes, isEmpty);
    });
  });

  group('photos', () {
    testWidgets('are added to a new note, opened and deleted', (tester) async {
      final picker = _Picker();
      await openNote(tester, picker: picker);
      await tap(tester, 'note_add_photo');
      await tap(tester, 'note_photo_camera');
      expect(picker.asked, [VisionImageSource.camera]);
      expect(server.notes['new1']!['photo_ids'], ['p2']);
      expect(sent('POST /notes/new1/photos').single, {
        'image_base64': base64Encode(_png),
        'mime_type': 'image/png',
      });

      await tap(tester, 'note_photo_p2');
      await tap(tester, 'photo_delete');
      expect(server.notes['new1']!['photo_ids'], isNotEmpty);
      await tap(tester, 'confirm_delete_button');
      expect(server.notes['new1']!['photo_ids'], isEmpty);
      expect(key('note_photo_p2'), findsNothing);
    });

    testWidgets('keep a note without words', (tester) async {
      await openNote(tester);
      await tap(tester, 'note_add_photo');
      await tap(tester, 'note_photo_camera');
      await leave(tester);
      expect(notes.notes.single.photoIds, ['p2']);
    });

    testWidgets('no picture leaves no note, and a failure is told', (
      tester,
    ) async {
      await openNote(tester);
      await tap(tester, 'note_add_photo');
      await tap(tester, 'note_photo_gallery');
      expect(server.writes, isEmpty);
      await leave(tester);

      server.add('a', title: 'A');
      await openNote(tester, id: 'a', picker: _Picker('No camera'));
      await tap(tester, 'note_add_photo');
      await tap(tester, 'note_photo_camera');
      expect(find.text('No camera'), findsOneWidget);
      server.failures['POST /notes/a/photos'] = (400, 'NOTE_PHOTOS_FULL');
      await leave(tester);
      await tester.pump(const Duration(seconds: 5));
      await openNote(tester, id: 'a');
      await tap(tester, 'note_add_photo');
      await tap(tester, 'note_photo_camera');
      expect(find.text('NOTE_PHOTOS_FULL'), findsOneWidget);
    });
  });

  group('photos in the text', () {
    Future<void> addPhoto(WidgetTester tester) async {
      await tap(tester, 'note_add_photo');
      await tap(tester, 'note_photo_camera');
    }

    bool hasFocus(WidgetTester tester, String name) =>
        tester.widget<TextField>(key(name)).focusNode!.hasFocus;

    double top(WidgetTester tester, String name) =>
        tester.getTopLeft(key(name)).dy;

    testWidgets('can be written below, and it stays there', (tester) async {
      server.add('a', title: 'A', body: 'top');
      await openNote(tester, id: 'a');
      await addPhoto(tester);
      expect(server.writes.map((write) => write.$1), ['POST /notes/a/photos']);
      await tester.enterText(key('note_part_2'), 'below');
      await leave(tester);
      expect(server.notes['a']!['body'], 'top\n![photo](p1)\nbelow');

      await openNote(tester, id: 'a');
      expect(textOf(tester, 'note_part_0'), 'top');
      expect(textOf(tester, 'note_part_2'), 'below');
      expect(
        top(tester, 'note_photo_p1'),
        allOf(
          greaterThan(top(tester, 'note_part_0')),
          lessThan(top(tester, 'note_part_2')),
        ),
      );
    });

    testWidgets('go where the text is written', (tester) async {
      server.add('a', title: 'A', body: 'first\n# End');
      await openNote(tester, id: 'a');
      await tester.showKeyboard(key('note_part_0'));
      await addPhoto(tester);
      expect(hasFocus(tester, 'note_part_2'), isTrue);
      await tester.enterText(key('note_part_2'), 'between');
      await leave(tester);
      expect(
        server.notes['a']!['body'],
        'first\n![photo](p1)\nbetween\n# End',
      );
    });

    testWidgets('take the place of an empty text', (tester) async {
      await openNote(tester);
      await addPhoto(tester);
      await leave(tester);
      expect(server.notes['new1']!['body'], '![photo](p2)');
    });

    testWidgets('of an older note come at the end, and a look stores nothing', (
      tester,
    ) async {
      server.add('a', title: 'A', body: 'words', photos: ['p', 'q']);
      await openNote(tester, id: 'a');
      expect(
        top(tester, 'note_photo_p'),
        greaterThan(top(tester, 'note_part_0')),
      );
      expect(
        top(tester, 'note_photo_q'),
        greaterThan(top(tester, 'note_photo_p')),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      await leave(tester);
      expect(server.writes, isEmpty);
    });

    testWidgets('can be written between and after', (tester) async {
      server.add(
        'a',
        title: 'A',
        body: '![photo](p)\n![photo](q)',
        photos: ['p', 'q'],
      );
      await openNote(tester, id: 'a');
      await tap(tester, 'note_below_photo_p');
      expect(hasFocus(tester, 'note_part_1'), isTrue);
      await tester.enterText(key('note_part_1'), 'between');
      // With text right below, a touch writes at its start.
      await tap(tester, 'note_below_photo_p');
      expect(
        tester
            .widget<TextField>(key('note_part_1'))
            .controller!
            .selection
            .baseOffset,
        0,
      );
      await tester.tapAt(const Offset(200, 760));
      await tester.pumpAndSettle();
      expect(hasFocus(tester, 'note_part_3'), isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.enterText(key('note_part_3'), 'after');
      await leave(tester);
      expect(
        server.notes['a']!['body'],
        '![photo](p)\nbetween\n![photo](q)\nafter',
      );
    });

    testWidgets('are dragged to another place', (tester) async {
      server.add(
        'a',
        title: 'A',
        body: '# One\n![photo](p)\nend',
        photos: ['p'],
      );
      await openNote(tester, id: 'a');
      final drag = await tester.startGesture(
        tester.getCenter(key('note_part_move_1')),
      );
      await tester.pump(const Duration(milliseconds: 50));
      for (var step = 0; step < 8; step++) {
        await drag.moveBy(const Offset(0, -10));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await drag.up();
      await tester.pumpAndSettle();
      await leave(tester);
      expect(server.notes['a']!['body'], '![photo](p)\n# One\nend');
      expect(tester.takeException(), isNull);
    });

    testWidgets('leave no line when they are deleted', (tester) async {
      server.add('a', title: 'A', body: 'a\n![photo](p)\nb', photos: ['p']);
      await openNote(tester, id: 'a');
      await tap(tester, 'note_photo_p');
      await tap(tester, 'photo_delete');
      await tap(tester, 'confirm_delete_button');
      expect(key('note_photo_p'), findsNothing);
      await leave(tester);
      expect(server.notes['a']!['body'], 'a\nb');
    });

    testWidgets('are not joined to the text below by Backspace', (
      tester,
    ) async {
      server.add('a', title: 'A', body: 'a\n![photo](p)\nb', photos: ['p']);
      await openNote(tester, id: 'a');
      Future<void> backspace() async {
        await tester.showKeyboard(key('note_part_2'));
        putCursor(tester, 'note_part_2', 0);
        await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
        await tester.pumpAndSettle();
      }

      await backspace();
      expect(textOf(tester, 'note_part_2'), 'b');
      expect(key('note_photo_p'), findsOneWidget);
      await tester.enterText(key('note_part_2'), '');
      await backspace();
      expect(key('note_part_2'), findsNothing);
      expect(hasFocus(tester, 'note_part_0'), isTrue);
      await leave(tester);
      expect(server.notes['a']!['body'], 'a\n![photo](p)');
    });

    testWidgets('are no text to summarize', (tester) async {
      server.add('a', body: '![photo](p)', photos: ['p']);
      await openNote(tester, id: 'a');
      await tap(tester, 'note_summarize');
      expect(find.text('There is no text yet'), findsOneWidget);
      await tap(tester, 'note_remind');
      expect(textOf(tester, 'create_reminder_title_field'), '');
    });
  });

  Future<void> backspaceAt(WidgetTester tester, String name, int at) async {
    await tester.showKeyboard(key(name));
    putCursor(tester, name, at);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();
  }

  /// Types one letter after the other, as a keyboard does.
  Future<void> type(WidgetTester tester, String letters) async {
    for (final letter in letters.split('')) {
      final value = tester
          .state<EditableTextState>(
            find.byWidgetPredicate(
              (widget) => widget is EditableText && widget.focusNode.hasFocus,
            ),
          )
          .textEditingValue;
      final at = value.selection.start < 0
          ? value.text.length
          : value.selection.start;
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: value.text.replaceRange(at, at, letter),
          selection: TextSelection.collapsed(offset: at + 1),
        ),
      );
      await tester.pumpAndSettle();
    }
  }

  group('lists', () {
    test('are read and written with their level, and numbers are counted', () {
      const body =
          '- a\n  - b\n  - [ ] c\n3. d\n  1. e\n  9. f\n9. g\n\n7. h\n- i\n'
          '    - text\n-no';
      expect(
        joinNote(splitNote(body)),
        '- a\n  - b\n  - [ ] c\n3. d\n  1. e\n  2. f\n4. g\n\n7. h\n- i\n'
        '    - text\n-no',
      );
      expect(splitNote('  - [x] a').single.indent, 1);
    });

    testWidgets('start at their sign, go on with Enter and end', (
      tester,
    ) async {
      await openNote(tester);
      await tap(tester, 'note_end');
      await type(tester, '1. one');
      pressEnter(tester);
      await tester.pumpAndSettle();
      await type(tester, 'two');
      pressEnter(tester);
      await tester.pumpAndSettle();
      pressEnter(tester);
      await tester.pumpAndSettle();
      await type(tester, '- dot');
      pressEnter(tester);
      await tester.pumpAndSettle();
      await type(tester, '- [ ] box');
      await leave(tester);
      expect(
        server.notes['new1']!['body'],
        '1. one\n2. two\n- dot\n- [ ] box',
      );
    });

    testWidgets('give the sign back with Backspace right away', (tester) async {
      server.add('a', title: 'A', body: 'milk');
      await openNote(tester, id: 'a');
      await tester.showKeyboard(key('note_part_0'));
      putCursor(tester, 'note_part_0', 0);
      await type(tester, '- ');
      expect(key('note_mark_0'), findsOneWidget);
      await backspaceAt(tester, 'note_part_0', 0);
      expect(key('note_mark_0'), findsNothing);
      expect(textOf(tester, 'note_part_0'), '- milk');
      await type(tester, 'oat ');
      pressEnter(tester);
      await tester.pumpAndSettle();
      expect(textOf(tester, 'note_part_0'), '- oat \nmilk');
      expect(key('note_mark_0'), findsNothing);
      await leave(tester);
    });

    testWidgets('are numbered again after moving and removing', (tester) async {
      server.add('a', title: 'A', body: '4. a\n5. b\n6. c');
      await openNote(tester, id: 'a');
      await tester.showKeyboard(key('note_part_0'));
      await tester.pumpAndSettle();
      await tap(tester, 'note_part_remove_0');
      expect(find.text('4.'), findsOneWidget);
      expect(find.text('6.'), findsNothing);
      final drag = await tester.startGesture(
        tester.getCenter(key('note_part_move_1')),
      );
      await tester.pump(const Duration(milliseconds: 50));
      for (var step = 0; step < 6; step++) {
        await drag.moveBy(const Offset(0, -10));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await drag.up();
      await tester.pumpAndSettle();
      await leave(tester);
      expect(server.notes['a']!['body'], '4. c\n5. b');
    });

    testWidgets('go one level in and out', (tester) async {
      server.add('a', title: 'A', body: '- a\n- b');
      await openNote(tester, id: 'a');
      // The first line has none above.
      await tester.drag(key('note_mark_0'), const Offset(60, 0));
      await tester.drag(key('note_mark_1'), const Offset(60, 0));
      await tester.pumpAndSettle();
      await tester.showKeyboard(key('note_part_1'));
      putCursor(tester, 'note_part_1', 1);
      pressEnter(tester);
      await tester.pumpAndSettle();
      await leave(tester);
      expect(server.notes['a']!['body'], '- a\n  - b\n  - ');

      await openNote(tester, id: 'a');
      await backspaceAt(tester, 'note_part_2', 0);
      await tester.drag(key('note_mark_1'), const Offset(-60, 0));
      await tester.pumpAndSettle();
      await leave(tester);
      expect(server.notes['a']!['body'], '- a\n- b\n- ');
    });

    testWidgets('count from one on a new level', (tester) async {
      server.add('a', title: 'A', body: '1. a\n2. b\n3. c');
      await openNote(tester, id: 'a');
      await tester.drag(key('note_mark_1'), const Offset(60, 0));
      await tester.pumpAndSettle();
      await leave(tester);
      expect(server.notes['a']!['body'], '1. a\n  1. b\n2. c');
    });

    testWidgets('show ticked lines in a folded group', (tester) async {
      const body = '- [x] one\n- [ ] two\n  - [x] three';
      server.add('a', title: 'A', body: body);
      await openNote(tester, id: 'a');
      expect(find.text('Done (2)'), findsOneWidget);
      expect(key('note_part_0'), findsNothing);
      await leave(tester);
      expect(server.writes, isEmpty);

      await openNote(tester, id: 'a');
      await tap(tester, 'note_done_group');
      expect(
        tester.getTopLeft(key('note_part_0')).dy,
        greaterThan(tester.getTopLeft(key('note_part_1')).dy),
      );
      await tap(tester, 'note_tick_0');
      expect(find.text('Done (1)'), findsOneWidget);
      await leave(tester);
      expect(
        server.notes['a']!['body'],
        '- [ ] one\n- [ ] two\n  - [x] three',
      );

      await openNote(tester, id: 'a');
      await tap(tester, 'note_ticked_menu');
      await tap(tester, 'note_keep_ticked');
      expect(find.text('Done (1)'), findsNothing);
      expect(key('note_part_2'), findsOneWidget);
      expect(await notes.keepsTickedInPlace(), isTrue);
      // The menu of the note holds the switch while there is no group.
      expect(key('note_ticked_menu'), findsNothing);
      await tap(tester, 'note_menu');
      expect(key('note_keep_ticked'), findsOneWidget);
      await tester.tapAt(const Offset(5, 400));
      await tester.pumpAndSettle();
      await leave(tester);
    });

    testWidgets('can be written above a first photo', (tester) async {
      server.add('a', title: 'A', body: '![photo](p)', photos: ['p']);
      await openNote(tester, id: 'a');
      await tap(tester, 'note_above_photo_p');
      await tester.enterText(key('note_part_0'), 'above');
      await leave(tester);
      expect(server.notes['a']!['body'], 'above\n![photo](p)');
    });

    testWidgets('fit a small screen with very large text', (tester) async {
      server.add(
        'a',
        title: 'A',
        body: '100. ${'word ' * 20}\n  - ${'word ' * 20}\n- [x] done',
      );
      await openNote(
        tester,
        id: 'a',
        size: const Size(320, 640),
        scale: 2,
      );
      await tester.dragUntilVisible(
        key('note_done_group'),
        find.byType(CustomScrollView),
        const Offset(0, -300),
      );
      await tap(tester, 'note_done_group');
      await tap(tester, 'note_ticked_menu');
      expect(tester.takeException(), isNull);
    });
  });

  group('reminders and deleting', () {
    testWidgets('a note rings, and its alarm goes with it', (tester) async {
      server.add('a', title: 'Exam topics');
      await openNote(tester, id: 'a');
      await tap(tester, 'note_remind');
      expect(textOf(tester, 'create_reminder_title_field'), 'Exam topics');
      await tap(tester, 'create_reminder_submit_button');
      expect(sent('POST /reminders').single!['note_id'], 'a');
      expect(find.textContaining('Reminder'), findsOneWidget);
      expect(alarms.syncedCount, 1);

      // A second touch changes the same reminder.
      await tap(tester, 'note_remind');
      expect(key('edit_reminder_title_field'), findsOneWidget);
      await leave(tester);

      await tapDelete(tester);
      await tap(tester, 'confirm_delete_cancel');
      expect(server.notes, isNotEmpty);
      await tapDelete(tester);
      expect(find.textContaining('Exam topics'), findsWidgets);
      await tap(tester, 'confirm_delete_button');
      expect(find.text('open'), findsOneWidget);
      expect(server.notes, isEmpty);
      expect(notes.notes, isEmpty);
      expect(alarms.syncedCount, 0);
    });

    testWidgets('a blank note has nothing to remind of', (tester) async {
      await openNote(tester);
      await tap(tester, 'note_remind');
      expect(find.text('Write something first'), findsOneWidget);
      await tapDelete(tester);
      await tap(tester, 'confirm_delete_button');
      expect(find.text('open'), findsOneWidget);
      expect(server.writes, isEmpty);
    });
  });

  group('summary', () {
    testWidgets('is asked for by touch and added on request', (tester) async {
      server.add('a', title: 'A', body: 'Long text');
      await openNote(tester, id: 'a');
      expect(sent('POST /notes/a/summary'), isEmpty);
      await tap(tester, 'note_summarize');
      expect(find.text('• Short'), findsOneWidget);
      await tap(tester, 'summary_button');
      await leave(tester);
      expect(server.notes['a']!['body'], 'Long text\n\n• Short');
    });

    testWidgets('needs text and a model', (tester) async {
      server
        ..add('a', title: 'A')
        ..failures['POST /notes/a/summary'] = (503, 'LLM_NOT_CONFIGURED');
      await openNote(tester, id: 'a');
      await tap(tester, 'note_summarize');
      expect(find.text('There is no text yet'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(server.writes, isEmpty);

      await tester.enterText(key('note_part_0'), 'Text');
      await tester.pumpAndSettle();
      // While the field is written in, the menu holds the summary.
      await tap(tester, 'note_menu');
      await tap(tester, 'note_menu_summarize');
      expect(find.text('LLM_NOT_CONFIGURED'), findsOneWidget);
      await tap(tester, 'summary_button');
      expect(opened, ['ai']);

      server.failures['POST /notes/a/summary'] = (502, 'BUSY');
      await tap(tester, 'note_summarize');
      server.failures.clear();
      await tap(tester, 'summary_button');
      expect(find.text('• Short'), findsOneWidget);
    });
  });

  testWidgets('a note fits a small screen with very large text', (
    tester,
  ) async {
    server.add(
      'a',
      title: 'Statistics of variance ' * 5,
      course: 'A course with a long name ' * 3,
      body: 'word ' * 60 + '\n- [ ] ${'tick ' * 20}\n- [x] done',
      photos: ['p'],
    );
    await openNote(tester, id: 'a', size: const Size(320, 640), scale: 2);
    expect(tester.takeException(), isNull);
    // The whole word is there, left of the buttons.
    expect(
      tester.getRect(find.text('Summarize')).right,
      lessThan(tester.getRect(key('note_heading')).left),
    );
    await tester.dragUntilVisible(
      key('note_photo_p'),
      find.byType(CustomScrollView),
      const Offset(0, -300),
    );
    await tap(tester, 'note_photo_p');
    expect(tester.takeException(), isNull);
  });

  group('bold, italic and struck through', () {
    TextEditingValue marked(
      String text,
      NoteMark mark, [
      int? from,
      int? to,
    ]) => toggleMark(
      TextEditingValue(
        text: text,
        selection: TextSelection(
          baseOffset: from ?? text.length,
          extentOffset: to ?? from ?? text.length,
        ),
      ),
      mark,
    );

    test('marks count only around words', () {
      expect(
        plainMarks('**bold** *italic*, ~~gone~~ ***both*** **🎉 party**.'),
        'bold italic, gone both 🎉 party.',
      );
      for (final plain in [
        '2*3*4 = 24, 2 * 3 * 4',
        '*.txt and *.md in src/*.js, lib/*',
        '**kwargs, **args and a~~b~~c',
        '*one\ntwo*',
      ]) {
        expect(plainMarks(plain), plain);
      }
    });

    test('go around the word or the selection, and away again', () {
      final bold = marked('say hello 🎉', NoteMark.bold, 6);
      expect(bold.text, 'say **hello** 🎉');
      expect(bold.selection.baseOffset, 8);
      final plain = toggleMark(bold, NoteMark.bold);
      expect(plain.text, 'say hello 🎉');
      expect(plain.selection.baseOffset, 6);

      final both = toggleMark(bold, NoteMark.italic);
      expect(both.text, 'say ***hello*** 🎉');
      expect(toggleMark(both, NoteMark.italic).text, 'say **hello** 🎉');
      expect(toggleMark(both, NoteMark.bold).text, 'say *hello* 🎉');

      expect(marked('one two', NoteMark.strike, 1, 5).text, '~~one two~~');
      expect(marked('a\nb c', NoteMark.italic, 0, 5).text, '*a*\n*b c*');
      expect(marked('a **b** c', NoteMark.bold, 0, 9).text, '**a b c**');
      final empty = marked('a ', NoteMark.bold);
      expect(empty.text, 'a ****');
      expect(toggleMark(empty, NoteMark.bold).text, 'a ');
    });

    testWidgets('show in the field, with muted marks', (tester) async {
      final field = MarkedTextController(text: '**big** 🎉 word');
      addTearDown(field.dispose);
      field.value = field.value.copyWith(
        composing: const TextRange(start: 11, end: 15),
      );
      late TextSpan span;
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Builder(
            builder: (context) {
              span = field.buildTextSpan(
                context: context,
                withComposing: true,
              );
              return const SizedBox();
            },
          ),
        ),
      );
      expect(span.toPlainText(), field.text);
      final parts = span.children!.cast<TextSpan>();
      expect(parts[0].style!.color, JarvisTokens.dark.textMuted);
      expect(parts[1].text, 'big');
      expect(parts[1].style!.fontWeight, FontWeight.w700);
      expect(parts.last.text, 'word');
      expect(parts.last.style!.decoration, TextDecoration.underline);
    });

    testWidgets('have buttons while a field is written in', (tester) async {
      server.add('a', title: 'A', body: 'word\n- [ ] milk');
      await openNote(tester, id: 'a');
      expect(key('note_bold'), findsNothing);
      await tester.showKeyboard(key('note_part_1'));
      await tester.pumpAndSettle();
      tester.widget<TextField>(key('note_part_1')).controller!.selection =
          const TextSelection(baseOffset: 0, extentOffset: 4);
      // The menu holds what the bar has no room for.
      expect(key('note_summarize'), findsNothing);
      await tap(tester, 'note_strike');
      await leave(tester);
      expect(server.notes['a']!['body'], 'word\n- [ ] ~~milk~~');
    });
  });

  group('colour and archive', () {
    testWidgets('a note gets a colour and goes to the archive and back', (
      tester,
    ) async {
      server.add('a', title: 'A');
      await openNote(tester, id: 'a');
      await tap(tester, 'note_menu');
      await tap(tester, 'note_color');
      await tap(tester, 'note_color_green');
      await tap(tester, 'note_menu');
      await tap(tester, 'note_archive');
      expect(find.text('open'), findsOneWidget);
      expect(server.notes['a']!['color'], 'green');
      expect(server.notes['a']!['is_archived'], isTrue);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(server.notes['a']!['is_archived'], isFalse);
      expect(notes.notes, hasLength(1));
    });

    Future<void> openList(
      WidgetTester tester, {
      Size size = const Size(390, 844),
      double scale = 1,
      List<String>? deleted,
    }) async {
      setView(tester, size, scale);
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: NotesScreen(
            controller: notes,
            onOpenNote: (note, {course}) => opened.add('${note?.id}'),
            onSearch: () {},
            onDeleted: deleted?.addAll,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> hold(WidgetTester tester, String name) async {
      await tester.longPress(key(name));
      await tester.pumpAndSettle();
    }

    testWidgets('several notes are picked by a long press', (tester) async {
      server
        ..add('a', title: 'One')
        ..add('b', title: 'Two')
        ..add('c', title: 'Three');
      final deleted = <String>[];
      await openList(tester, deleted: deleted);

      await hold(tester, 'note_a');
      await tap(tester, 'note_b');
      expect(opened, isEmpty);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(key('notes_shelve'), findsNothing);

      await hold(tester, 'note_a');
      await tap(tester, 'note_b');
      await tap(tester, 'notes_pin');
      expect(server.notes['a']!['is_pinned'], isTrue);
      expect(server.notes['b']!['is_pinned'], isTrue);

      await hold(tester, 'note_a');
      await tap(tester, 'notes_menu');
      await tap(tester, 'notes_color');
      await tap(tester, 'note_color_red');
      expect(server.notes['a']!['color'], 'red');

      await hold(tester, 'note_a');
      await tap(tester, 'note_b');
      await tap(tester, 'notes_shelve');
      expect(key('note_a'), findsNothing);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(key('note_a'), findsOneWidget);

      await hold(tester, 'note_c');
      await tap(tester, 'notes_shelve');
      await tap(tester, 'notes_archive');
      expect(key('note_c'), findsOneWidget);
      expect(key('note_a'), findsNothing);
      await hold(tester, 'note_c');
      await tap(tester, 'notes_shelve');
      expect(server.notes['c']!['is_archived'], isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await hold(tester, 'note_a');
      await tap(tester, 'note_b');
      await tap(tester, 'notes_menu');
      await tap(tester, 'notes_delete');
      expect(find.text('Delete 2 notes?'), findsOneWidget);
      await tap(tester, 'confirm_delete_button');
      expect(server.notes.keys, ['c']);
      expect(deleted, unorderedEquals(['a', 'b']));
    });

    testWidgets('fit a small screen with very large text', (tester) async {
      server.add('a', title: 'A', body: 'word');
      await openList(tester, size: const Size(320, 640), scale: 2);
      await hold(tester, 'note_a');
      await tap(tester, 'notes_menu');
      await tap(tester, 'notes_color');
      expect(tester.takeException(), isNull);
      await tap(tester, 'note_color_blue');

      await openNote(tester, id: 'a', size: const Size(320, 640), scale: 2);
      await tester.showKeyboard(key('note_part_0'));
      await tester.pumpAndSettle();
      expect(key('note_bold'), findsOneWidget);
      await tap(tester, 'note_menu');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a tint keeps text readable in both themes', (tester) async {
      for (final theme in [JarvisTheme.light(), JarvisTheme.dark()]) {
        late BuildContext context;
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Builder(
              builder: (built) {
                context = built;
                return const SizedBox();
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        final tokens = context.jarvis;
        for (final hue in JarvisHue.values) {
          for (final base in [tokens.bgCanvas, tokens.bgSurface]) {
            final tint = noteTint(context, base, hue.name).computeLuminance();
            for (final text in [tokens.textPrimary, tokens.textSecondary]) {
              final light = text.computeLuminance();
              final ratio = light > tint
                  ? (light + 0.05) / (tint + 0.05)
                  : (tint + 0.05) / (light + 0.05);
              expect(ratio, greaterThan(4.5), reason: '$hue');
            }
          }
        }
      }
    });
  });

  testWidgets('Today leads to the notes', (tester) async {
    setView(tester, const Size(390, 844), 1);
    server.add('a', title: 'Anova');
    final client = server.client();
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: JarvisShell(
          authController: AuthController(
            apiClient: client,
            storage: client.storage,
            notificationScheduler: alarms,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'home_open_features');
    await tap(tester, 'feature_notes');
    await tap(tester, 'note_a');
    expect(textOf(tester, 'note_title'), 'Anova');
    // A course that only has a grade can be chosen as well.
    await tap(tester, 'note_course');
    await tap(tester, 'course_Machine Learning');
    expect(find.text('Machine Learning'), findsOneWidget);
    await leave(tester);
    expect(server.notes['a']!['course'], 'Machine Learning');
  });

  ActionProposalItem ask(String action, Map<String, dynamic> payload) =>
      ActionProposalItem.fromJson({
        'id': 'p',
        'action_type': action,
        'payload': payload,
      });

  testWidgets('the chat shows the text it wants to write', (tester) async {
    for (final (proposal, words, isFinal) in [
      (
        ask('update_note', {
          'note_title': 'Anova',
          'add_text': 'F = MSB / MSW',
        }),
        'F = MSB / MSW',
        false,
      ),
      (
        ask('delete_note', {'note_title': 'Anova', 'photo_count': 2}),
        'Delete note "Anova"',
        true,
      ),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ApprovalActionCard(
                proposalId: proposal.id,
                actionType: proposal.actionType,
                title: proposal.displayTitle,
                payload: proposal.payload,
                status: 'pending',
                onApprove: () async {},
                onEditApprove: (_) async {},
                onReject: () async {},
              ),
            ),
          ),
        ),
      );
      expect(find.text(words), findsOneWidget);
      expect(
        find.text('This cannot be taken back'),
        isFinal ? findsOneWidget : findsNothing,
      );
    }
  });

  test('a question about a note names it', () {
    expect(
      ask('delete_note', {'note_title': 'Anova'}).displayTitle,
      'Delete note "Anova"',
    );
    expect(
      ask('update_note', {'note_title': 'Anova', 'title': 'B'}).displayTitle,
      'Change note "Anova"',
    );
  });
}
