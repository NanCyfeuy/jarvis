import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/note_item.dart';
import '../../core/motion.dart';
import '../../core/network/api_models.dart';
import '../../core/theme.dart';
import '../../core/vision/vision_image_picker.dart';
import '../../shared/widgets/app_ui.dart';
import '../tasks/confirm_delete_dialog.dart';
import '../tasks/course_sheet.dart';
import '../tasks/reminder_form_sheet.dart';
import '../tasks/task_labels.dart';
import '../tasks/tasks_controller.dart';
import '../tasks/tasks_format.dart';
import 'note_colors.dart';
import 'note_marks.dart';
import 'note_photo.dart';
import 'note_summary_sheet.dart';
import 'note_text.dart';
import 'notes_controller.dart';

/// Reads and writes one note. What is written is stored on its own.
class NoteScreen extends StatefulWidget {
  const NoteScreen({
    super.key,
    required this.controller,
    required this.tasksController,
    required this.courses,
    required this.onOpenAiSettings,
    this.onMakeCards,
    this.note,
    this.course,
    this.picker,
  });

  final NotesController controller;
  final TasksController tasksController;

  /// The courses to choose from, beside those of other notes.
  final List<String> Function() courses;
  final VoidCallback onOpenAiSettings;

  /// Makes flash cards from the stored note.
  final void Function(String id, String name, String? course)? onMakeCards;

  /// Null writes a new note, which belongs to [course].
  final NoteItem? note;
  final String? course;
  final VisionImagePicker? picker;

  @override
  State<NoteScreen> createState() => _NoteScreenState();
}

/// A [NotePart] while it is written.
class _Part {
  _Part(NotePart part)
    : text = MarkedTextController(text: part.text),
      kind = part.kind,
      indent = part.indent,
      number = part.number;

  final TextEditingController text;
  final FocusNode focus = FocusNode();
  NoteLine kind;
  int indent;
  int number;

  /// The text before the last change in the field.
  String was = '';

  NotePart get value =>
      NotePart(text: text.text, kind: kind, indent: indent, number: number);

  bool get isBlank => text.text.trim().isEmpty;

  /// A photo has no field: its text is the id.
  bool get isPhoto => kind == NoteLine.photo;

  void dispose() {
    text.dispose();
    focus.dispose();
  }
}

class _NoteScreenState extends State<NoteScreen> {
  static const _saveDelay = Duration(milliseconds: 1500);

  /// Large enough to read a whiteboard, small enough for a backup.
  static const _photoSide = 1280.0;
  static const _photoQuality = 75;

  late final VisionImagePicker _picker =
      widget.picker ??
      DeviceVisionImagePicker(maxSide: _photoSide, quality: _photoQuality);
  late final AppLifecycleListener _lifecycle;

  final TextEditingController _title = TextEditingController();
  final FocusNode _titleFocus = FocusNode();
  List<_Part> _parts = [];
  late String? _course = widget.course;
  bool _isPinned = false;
  String? _color;
  bool _isArchived = false;
  List<String> _photoIds = const [];
  DateTime _createdAt = DateTime.now();

  String? _id;
  bool _isOpen = false;
  Object? _openError;

  /// The fields as the server has them.
  Map<String, Object?> _stored = const {};

  /// The fields when the page closed.
  Map<String, Object?>? _last;
  Timer? _timer;
  Future<void> _queue = Future.value();
  bool _isUnsaved = false;
  String? _problem;
  bool _isAddingPhoto = false;

  /// The photo whose grip is held.
  _Part? _held;
  bool _isGone = false;
  bool _keepsTicked = false;
  bool _showsDone = false;

  /// How far the mark of a line was dragged sideways.
  double _dragged = 0;

  /// The last change of typed signs into lines, until anything else happens:
  /// [parts] came of [body], and the cursor went to [target].
  ({List<_Part> parts, _Part target, String body, int cursor})? _auto;

  NotesController get _controller => widget.controller;
  bool get _isNew => widget.note == null;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onInactive: _save, onResume: _refresh);
    _readPreference();
    final note = widget.note;
    if (note != null) {
      _id = note.id;
      _load();
    } else {
      _parts = _partsOf('');
      _stored = {..._fields(), 'course': null};
      _isOpen = true;
      _titleFocus.requestFocus();
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    if (_isOpen && !_isGone) {
      _last = _fields();
      _finish();
    }
    _timer?.cancel();
    _title.dispose();
    _titleFocus.dispose();
    for (final part in _parts) {
      part.dispose();
    }
    super.dispose();
  }

  /// The parts of what is typed or pasted into a field, where nothing is a photo.
  List<_Part> _partsOf(String body, {Set<int> asText = const {}}) => [
    for (final part in splitNote(body, photos: false, asText: asText))
      _Part(part),
  ];

  Future<void> _readPreference() async {
    try {
      final keeps = await _controller.keepsTickedInPlace();
      if (mounted && keeps != _keepsTicked) {
        setState(() => _keepsTicked = keeps);
      }
    } catch (_) {
      // The default stays.
    }
  }

  void _keepTicked(bool keeps) {
    setState(() => _keepsTicked = keeps);
    unawaited(_controller.setKeepsTickedInPlace(keeps).catchError((_) {}));
  }

  /// Whether a part is shown in the group of ticked lines.
  bool _isGrouped(_Part part) => !_keepsTicked && part.kind == NoteLine.done;

  bool _isFolded(_Part part) => !_showsDone && _isGrouped(part);

  /// The parts that keep their place on the page.
  List<_Part> get _open => [
    for (final part in _parts)
      if (!_isGrouped(part)) part,
  ];

  /// A folded line has no field, and would take the focus when it gets one.
  void _focus(_Part part) {
    if (!_isFolded(part)) {
      part.focus.requestFocus();
    }
  }

  /// Each numbered line with the first line of its run.
  Map<_Part, _Part> _runs() {
    final heads = <int, _Part>{};
    final runs = <_Part, _Part>{};
    for (final part in _parts) {
      if (part.indent == 0) {
        heads.remove(1);
      }
      if (part.kind == NoteLine.number) {
        runs[part] = heads.putIfAbsent(part.indent, () => part);
      } else {
        heads.remove(part.indent);
      }
    }
    return runs;
  }

  /// Counts the numbers after a change. [before] and [numbers] are the runs and
  /// what their lines said until then, so that a run goes on from where it
  /// started when its first line moved or went.
  void _renumber(Map<_Part, _Part> before, Map<_Part, int> numbers) {
    final after = _runs();
    for (final head in after.values.toSet()) {
      final run = [
        for (final MapEntry(:key, :value) in after.entries)
          if (value == head) key,
      ];
      var start = head.number;
      if (before[head] case final old?) {
        final starts = [
          for (final part in run)
            if (before[part] == part) numbers[part]!,
        ];
        if (starts.isNotEmpty) {
          start = starts.reduce((a, b) => a < b ? a : b);
        } else if (!after.containsKey(old)) {
          start = numbers[old]!;
        }
      }
      for (final (index, part) in run.indexed) {
        part.number = start + index;
      }
    }
  }

  Future<void> _load() async {
    setState(() => _openError = null);
    try {
      final note = await _controller.fetch(_id!);
      if (!mounted) {
        return;
      }
      setState(() => _show(note));
    } catch (error) {
      if (mounted) {
        setState(() => _openError = error);
      }
    }
  }

  void _show(NoteItem note) {
    _title.text = note.title;
    _auto = null;
    _parts = [
      for (final part in splitNoteWithPhotos(note.body, note.photoIds))
        _Part(part),
    ];
    _renumber(const {}, const {});
    _course = note.course;
    _isPinned = note.isPinned;
    _color = note.color;
    _isArchived = note.isArchived;
    _photoIds = note.photoIds;
    _createdAt = note.createdAt;
    // As this page would write them, so that a look changes nothing.
    _stored = _fields();
    _isOpen = true;
  }

  /// The assistant can have changed the note while the app was away. Without
  /// this the next letter would write the old text over it.
  Future<void> _refresh() async {
    bool isBusy() =>
        !mounted || !_isOpen || _isGone || _isUnsaved || _isAddingPhoto;
    final id = _id;
    if (id == null || isBusy()) {
      return;
    }
    try {
      await _queue;
      final note = await _controller.fetch(id);
      if (isBusy() ||
          (note.title.trim() == _stored['title'] &&
              _sameText(note, '${_stored['body']}') &&
              listEquals(note.photoIds, _photoIds) &&
              note.course == _stored['course'] &&
              note.isPinned == _stored['is_pinned'] &&
              note.color == _stored['color'] &&
              note.isArchived == _stored['is_archived'])) {
        return;
      }
      final old = _parts;
      setState(() => _show(note));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final part in old) {
          part.dispose();
        }
      });
    } catch (_) {
      // What is on the screen stays.
    }
  }

  /// Whether the server has the [stored] text, read as this page reads it.
  /// Spaces at the end are not kept everywhere.
  static bool _sameText(NoteItem note, String stored) =>
      joinNote(
        splitNoteWithPhotos(note.body, note.photoIds),
      ).trimRight() ==
      joinNote(splitNote(stored)).trimRight();

  Map<String, Object?> _fields() =>
      _last ??
      {
        'title': _title.text.trim(),
        'body': joinNote([for (final part in _parts) part.value]),
        'course': _course,
        'is_pinned': _isPinned,
        'color': _color,
        'is_archived': _isArchived,
      };

  static bool _isBlank(Map<String, Object?> fields) =>
      fields['title'] == '' &&
      splitNote('${fields['body']}').every((part) => part.text.trim().isEmpty);

  /// Something was written: it is stored after a moment.
  void _changed() {
    _auto = null;
    _timer?.cancel();
    _timer = Timer(_saveDelay, _save);
    if (!_isUnsaved) {
      setState(() => _isUnsaved = true);
    }
  }

  void _change(VoidCallback change) {
    final runs = _runs();
    final numbers = {for (final part in runs.keys) part: part.number};
    setState(() {
      change();
      _renumber(runs, numbers);
    });
    _changed();
  }

  /// Stores what is not stored yet, one request after the other. False when
  /// that failed.
  Future<bool> _save({bool creates = false}) {
    _timer?.cancel();
    final result = _queue.then((_) => _saveNow(creates: creates));
    _queue = result;
    return result;
  }

  Future<bool> _saveNow({required bool creates}) async {
    if (!_isOpen || _isGone) {
      return true;
    }
    final fields = _fields();
    final changes = {
      for (final MapEntry(:key, :value) in fields.entries)
        if (value != _stored[key]) key: value,
    };
    String? problem;
    if ('${fields['body']}'.length > kMaxNoteLength) {
      problem = tr(
        'This note is too long. Move a part of it to a new note.',
        'Catatan ini terlalu panjang. Pindahkan sebagian ke catatan baru.',
      );
    } else if (_id == null
        ? creates || !_isBlank(fields)
        : changes.isNotEmpty) {
      try {
        final note = await _controller.save(changes, id: _id);
        _id = note.id;
        _createdAt = note.createdAt;
        _stored = fields;
      } catch (error) {
        problem = describeError(error);
      }
    }
    if (mounted) {
      setState(() {
        _problem = problem;
        _isUnsaved = problem != null || (_timer?.isActive ?? false);
      });
    }
    return problem == null;
  }

  /// Stores the rest when the page is closed, and forgets a new note in which
  /// nothing stayed.
  Future<void> _finish() async {
    await _save();
    final id = _id;
    if (_isNew &&
        id != null &&
        _photoIds.isEmpty &&
        !_isAddingPhoto &&
        _isBlank(_fields())) {
      try {
        await _controller.remove(id);
      } catch (_) {
        // It stays as an empty note, which the user can delete.
      }
    }
    await _controller.load();
  }

  Future<void> _leave() async {
    if (await _save()) {
      if (mounted) {
        // Lets the page close once it is known that nothing waits.
        setState(() => _isUnsaved = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            Navigator.of(context).pop();
          }
        });
      }
      return;
    }
    if (!mounted) {
      return;
    }
    final leaves = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Not saved', 'Belum tersimpan')),
        content: Text(_problem ?? ''),
        actions: [
          TextButton(
            key: const Key('note_leave'),
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: context.jarvis.semanticDanger,
            ),
            child: Text(tr('Discard changes', 'Buang perubahan')),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Stay', 'Tetap di sini')),
          ),
        ],
      ),
    );
    if (leaves == true && mounted) {
      _isGone = true;
      Navigator.of(context).pop();
    }
  }

  void _say(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
  }

  void _insert(int index, _Part part) {
    _change(() => _parts.insert(index, part));
    _focus(part);
  }

  /// Takes a part out. Its field still uses it in this frame.
  void _drop(_Part part) {
    _parts.remove(part);
    if (_parts.isEmpty) {
      _parts = _partsOf('');
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => part.dispose());
  }

  void _removePart(_Part part) {
    final index = _parts.indexOf(part);
    final line = part.value;
    final isBlank = part.isBlank;
    _change(() => _drop(part));
    _focusNear(index);
    if (!isBlank) {
      showUndoBar(
        ScaffoldMessenger.of(context),
        tr('Line removed', 'Baris dihapus'),
        // The height of the bar with the buttons of the note.
        above: JarvisSpacing.minTouchTarget + 8,
        onUndo: () {
          if (mounted) {
            _insert(index.clamp(0, _parts.length), _Part(line));
          }
        },
      );
    }
  }

  /// Writes on at the nearest text above the place [index], or else below it.
  void _focusNear(int index) {
    bool takesText(_Part part) => !part.isPhoto && !_isFolded(part);
    var at = _parts.lastIndexWhere(
      takesText,
      (index - 1).clamp(0, _parts.length - 1),
    );
    if (at < 0) {
      at = _parts.indexWhere(takesText);
    }
    if (at < 0) {
      FocusManager.instance.primaryFocus?.unfocus();
    } else {
      _parts[at].focus.requestFocus();
    }
  }

  /// Backspace at the start of a part, where its field has nothing to delete.
  KeyEventResult _keyPressed(_Part part, KeyEvent event) {
    final selection = part.text.selection;
    final isAtStart =
        part.text.text.isEmpty ||
        (selection.isCollapsed && selection.baseOffset == 0);
    return event is! KeyUpEvent &&
            event.logicalKey == LogicalKeyboardKey.backspace &&
            isAtStart &&
            (_takeBack(part) || _outdentEmpty(part) || _joinPrevious(part))
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  /// Gives the typed signs back as text, right after they became a line.
  bool _takeBack(_Part part) {
    final auto = _auto;
    if (auto == null || auto.target != part) {
      return false;
    }
    final index = _parts.indexOf(auto.parts.first);
    final typed = _Part(NotePart(text: auto.body, kind: NoteLine.text));
    typed.text.selection = TextSelection.collapsed(offset: auto.cursor);
    _change(
      () => _parts.replaceRange(index, index + auto.parts.length, [typed]),
    );
    typed.focus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final old in auto.parts) {
        old.dispose();
      }
    });
    return true;
  }

  bool _outdentEmpty(_Part part) {
    if (part.indent == 0 || part.text.text.isNotEmpty) {
      return false;
    }
    _setIndent(part, 0);
    return true;
  }

  /// A line that is the first of its new level counts from one.
  void _setIndent(_Part part, int indent) => _change(() {
    part.indent = indent;
    part.number = 1;
  });

  /// Writes the line at the start of [part] behind the one above it. The first
  /// line of the note, and one below a photo, becomes text. An empty text below
  /// a photo goes. False when there is nothing to do.
  bool _joinPrevious(_Part part) {
    final index = _parts.indexOf(part);
    final isGrouped = _isGrouped(part);
    final above = index == 0
        ? -1
        : _parts.lastIndexWhere(
            (other) => _isGrouped(other) == isGrouped,
            index - 1,
          );
    if (above < 0 || _parts[above].isPhoto) {
      if (part.kind == NoteLine.text) {
        if (index == 0 || !part.isBlank) {
          return false;
        }
        _change(() => _drop(part));
        _focusNear(index);
        return true;
      }
      _change(() {
        part.kind = NoteLine.text;
        part.indent = 0;
      });
      part.focus.requestFocus();
      return true;
    }
    final previous = _parts[above];
    final text = part.text.text;
    final lineEnd = previous.kind == NoteLine.text ? -1 : text.indexOf('\n');
    final start = previous.text.text;
    _change(() {
      previous.text.value = TextEditingValue(
        text: start + (lineEnd < 0 ? text : text.substring(0, lineEnd)),
        selection: TextSelection.collapsed(offset: start.length),
      );
      if (lineEnd < 0) {
        _drop(part);
      } else {
        part.text.text = text.substring(lineEnd + 1);
      }
    });
    previous.focus.requestFocus();
    return true;
  }

  /// Moves a part to another place among those of [_open]. The empty place to
  /// write in stays last.
  void _move(int from, int to) {
    _change(() {
      final shown = _open;
      final last = _parts.last;
      final hasOpenEnd = last.kind == NoteLine.text && last.isBlank;
      if (hasOpenEnd) {
        _parts.removeLast();
        shown.remove(last);
      }
      if (from < shown.length) {
        final part = shown.removeAt(from);
        _parts.remove(part);
        final at = to.clamp(0, shown.length);
        _parts.insert(
          at < shown.length
              ? _parts.indexOf(shown[at])
              : shown.isEmpty
              ? _parts.length
              : _parts.indexOf(shown.last) + 1,
          part,
        );
      }
      if (hasOpenEnd) {
        _parts.add(last);
      }
    });
  }

  /// The field that is written in, or the last one.
  int get _current {
    final index = _parts.indexWhere((part) => part.focus.hasFocus);
    return index < 0 ? _parts.length - 1 : index;
  }

  /// Gives the lines of text that are selected, or the one with the cursor,
  /// the sign of [kind]. False when no such line is written in.
  bool _signLines(_Part part, NoteLine kind) {
    final selection = part.text.selection;
    if (!part.focus.hasFocus ||
        part.kind != NoteLine.text ||
        part.isBlank ||
        !selection.isValid) {
      return false;
    }
    final text = part.text.text;
    final start = selection.start == 0
        ? 0
        : text.lastIndexOf('\n', selection.start - 1) + 1;
    final lines = text.substring(start, selection.end).split('\n');
    final signed = [
      for (final line in lines)
        line.isEmpty && lines.length > 1 ? line : '${kind.sign}$line',
    ].join('\n');
    final first = '\n'.allMatches(text.substring(0, start)).length;
    _split(
      part,
      text.replaceRange(start, selection.end, signed),
      start + signed.length,
      asText: {
        for (final (at, line) in text.split('\n').indexed)
          if ((at < first || at >= first + lines.length) &&
              signOf(line) != null)
            at,
      },
    );
    return true;
  }

  /// A new line after the field that is written in. An empty place for text
  /// becomes the line itself.
  void _addLine(NoteLine kind) {
    final index = _current;
    final part = _parts[index];
    if (part.kind == NoteLine.text && part.isBlank) {
      _change(() => part.kind = kind);
      part.focus.requestFocus();
      return;
    }
    _insert(index + 1, _Part(NotePart(text: '', kind: kind)));
  }

  /// Makes lines to tick of the text that is written in, or text of an empty
  /// line to tick.
  void _toggleTick() {
    final part = _parts[_current];
    if (part.focus.hasFocus && part.kind.isTick && part.isBlank) {
      _change(() => part.kind = NoteLine.text);
      part.focus.requestFocus();
    } else if (!_signLines(part, NoteLine.open)) {
      _addLine(NoteLine.open);
    }
  }

  /// Makes a heading of the line with the cursor, or text of a heading.
  void _toggleHeading() {
    final part = _parts[_current];
    if (part.focus.hasFocus && part.kind == NoteLine.heading) {
      _change(() => part.kind = NoteLine.text);
      part.focus.requestFocus();
    } else if (!_signLines(part, NoteLine.heading)) {
      _addLine(NoteLine.heading);
    }
  }

  /// Puts the parts of [body] in the place of [part]. The cursor stays at its
  /// letter, which is at [cursor] in [body].
  (List<_Part>, _Part) _split(
    _Part part,
    String body,
    int cursor, {
    Set<int> asText = const {},
  }) {
    final parts = _partsOf(body, asText: asText);
    final lineEnd = body.indexOf('\n', cursor);
    // The start of a line changes, so the place is counted from its end.
    final fromEnd = (lineEnd < 0 ? body.length : lineEnd) - cursor;
    var line = '\n'.allMatches(body.substring(0, cursor)).length;
    var target = parts.last;
    for (final part in parts) {
      final lines = part.text.text.split('\n');
      if (line < lines.length) {
        final end = lines.take(line + 1).join('\n').length;
        part.text.selection = TextSelection.collapsed(
          offset: (end - fromEnd).clamp(end - lines[line].length, end),
        );
        target = part;
        break;
      }
      line -= lines.length;
    }
    final index = _parts.indexOf(part);
    _change(() => _parts.replaceRange(index, index + 1, parts));
    _focus(target);
    // The field still uses them in this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => part.dispose());
    return (parts, target);
  }

  /// A line that gets the sign of another kind becomes one.
  void _textChanged(_Part part) {
    final text = part.text.text;
    if (hasSigns(text)) {
      final kept = keptSigns(part.was, text);
      if (splitNote(
        text,
        photos: false,
        asText: kept,
      ).any((line) => line.kind != NoteLine.text)) {
        final at = part.text.selection.baseOffset;
        final cursor = at < 0 ? text.length : at;
        final before = text.substring(0, cursor);
        final typed = before.substring(before.lastIndexOf('\n') + 1);
        final (parts, target) = _split(part, text, cursor, asText: kept);
        // Only when the sign was the last that was typed.
        if (typed.isNotEmpty && signOf(typed) == typed) {
          _auto = (parts: parts, target: target, body: text, cursor: cursor);
        }
        return;
      }
    }
    _changed();
  }

  /// Enter in a heading or a line to tick, and pasted text, bring a new line
  /// into its field. What comes after it goes on below.
  void _lineChanged(_Part part) {
    final text = part.text.text;
    final lineEnd = text.indexOf('\n');
    if (lineEnd < 0) {
      // "- [ ] " is typed over a bullet, which "- " has made already.
      final box = RegExp(r'^(?:- )?\[([ xX])\] ').firstMatch(text);
      if (part.kind == NoteLine.bullet && box != null) {
        final at = part.text.selection.baseOffset;
        _change(() {
          part.kind = box[1] == ' ' ? NoteLine.open : NoteLine.done;
          part.text.value = TextEditingValue(
            text: text.substring(box.end),
            selection: TextSelection.collapsed(
              offset: (at - box.end).clamp(0, text.length - box.end),
            ),
          );
        });
        return;
      }
      _changed();
      return;
    }
    if (part.kind.isItem && text.trim().isEmpty) {
      // Enter on an empty line takes the indent away, and then ends the list.
      _change(() {
        part.text.clear();
        if (part.indent > 0) {
          part.indent = 0;
        } else {
          part.kind = NoteLine.text;
        }
      });
      part.focus.requestFocus();
      return;
    }
    final at = part.text.selection.baseOffset;
    // Where the cursor is, counted from the end, as the start of lines changes.
    final fromEnd = at < 0 ? 0 : text.length - at;
    var first = NotePart(
      text: text.substring(0, lineEnd),
      kind: part.kind,
      indent: part.indent,
    );
    final pasted = splitNote(first.text).first;
    if (part.kind.isTick && pasted.kind.isTick) {
      first = pasted;
    }
    final rest = text.substring(lineEnd + 1);
    final index = _parts.indexOf(part) + 1;
    final next = index < _parts.length ? _parts[index] : null;
    final List<_Part> added;
    if (part.kind != NoteLine.heading) {
      final lines = rest.split('\n');
      added = [
        for (final (number, line) in lines.indexed)
          // An empty one only to go on writing in.
          if (line.trim().isNotEmpty || number == lines.length - 1)
            _Part(_lineOf(line, part)),
      ];
    } else if (rest.isEmpty && next?.kind == NoteLine.text) {
      added = const [];
    } else {
      added = _partsOf(rest);
    }
    _change(() {
      part.text.text = first.text.trimRight();
      part.kind = first.kind;
      part.indent = first.indent;
      _parts.insertAll(index, added);
    });
    final target = added.isEmpty ? next! : added.last;
    target.text.selection = TextSelection.collapsed(
      offset: added.isEmpty
          ? 0
          : (target.text.text.length - fromEnd).clamp(
              0,
              target.text.text.length,
            ),
    );
    _focus(target);
  }

  /// A new line after [part]. A pasted one with the sign of a list keeps its
  /// own kind, without the sign.
  static NotePart _lineOf(String line, _Part part) {
    final pasted = splitNote(line).first;
    return pasted.kind.isItem
        ? pasted
        : NotePart(
            text: line.trimLeft(),
            kind: part.kind == NoteLine.done ? NoteLine.open : part.kind,
            indent: part.indent,
          );
  }

  /// A touch right below a photo writes between it and what follows.
  void _writeBelow(_Part photo) {
    final index = _parts.indexOf(photo) + 1;
    if (index < _parts.length && _parts[index].kind == NoteLine.text) {
      final next = _parts[index];
      next.text.selection = const TextSelection.collapsed(offset: 0);
      next.focus.requestFocus();
      return;
    }
    _writeIn(index);
  }

  void _writeIn(int index) {
    final part = _Part(const NotePart(text: '', kind: NoteLine.text));
    setState(() => _parts.insert(index, part));
    part.focus.requestFocus();
  }

  /// A touch below the text goes on writing at its end.
  void _writeAtEnd() {
    if (_parts.last.kind != NoteLine.text) {
      setState(
        () => _parts.add(
          _Part(const NotePart(text: '', kind: NoteLine.text)),
        ),
      );
    }
    _parts.last.focus.requestFocus();
  }

  Future<void> _pickCourse() async {
    // A project of tasks can have the same name as having no course.
    final none = noteCourse(null);
    bool isNone(String course) => course.toLowerCase() == none.toLowerCase();
    final picked = await pickCourse(
      context,
      distinctCourses([
        ...widget.courses(),
        ..._controller.courses,
        ?_course,
      ]).where((course) => !isNone(course)).toList(),
      _course,
      none: none,
    );
    if (picked != null && mounted) {
      _change(() => _course = picked.isEmpty || isNone(picked) ? null : picked);
    }
  }

  String get _name {
    final fields = _fields();
    final title = '${fields['title']}';
    final lines = [
      title,
      for (final part in _parts)
        if (!part.isPhoto) part.text.text,
    ];
    final name = lines
        .expand((text) => text.split('\n'))
        .map((line) => plainMarks(line).trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => '');
    return name.length > 100 ? name.substring(0, 100) : name;
  }

  Future<void> _remind() async {
    if (_isBlank(_fields())) {
      _say(tr('Write something first', 'Tulis sesuatu dulu untuk diingatkan'));
      return;
    }
    if (!await _save()) {
      _say(_problem ?? '');
      return;
    }
    if (!mounted) {
      return;
    }
    final tasks = widget.tasksController;
    await showTasksSheet(
      context,
      ReminderFormSheet(
        controller: tasks,
        reminder: tasks.reminderOfNote(_id!),
        noteId: _id,
        initialTitle: _name,
      ),
    );
  }

  Future<void> _delete() async {
    final name = _name;
    final isSure = await confirmDelete(
      context,
      kind: tr('note', 'catatan'),
      name: name.isEmpty ? tr('Untitled', 'Tanpa judul') : name,
    );
    if (!isSure || !mounted) {
      return;
    }
    // What is being stored must not come after it.
    _timer?.cancel();
    await _queue;
    final id = _id;
    if (id != null) {
      try {
        await _controller.remove(id);
      } catch (error) {
        if (error is! ApiException || error.statusCode != 404) {
          _say(describeError(error));
          return;
        }
      }
      // Its reminders went with it, and their alarms have to go too.
      final tasks = widget.tasksController;
      if (tasks.reminders.any((reminder) => reminder.noteId == id)) {
        unawaited(tasks.load());
      }
      unawaited(_controller.load());
    }
    _isGone = true;
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  /// The text field of the body that is written in, or null.
  _Part? get _writtenIn =>
      _parts.where((part) => part.focus.hasFocus).firstOrNull;

  void _format(NoteMark mark) {
    final part = _writtenIn;
    if (part == null) {
      return;
    }
    final next = toggleMark(part.text.value, mark);
    if (next.text != part.text.text) {
      _change(() => part.text.value = next);
    }
  }

  Future<void> _pickColor() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final picked = await pickNoteColor(context, _color);
    if (picked != null && mounted) {
      _change(() => _color = picked.isEmpty ? null : picked);
    }
  }

  /// Puts the note away, with a way back, or brings it back.
  Future<void> _toggleArchive() async {
    if (_isBlank(_fields())) {
      _say(tr('Write something first', 'Tulis sesuatu dulu'));
      return;
    }
    final archives = !_isArchived;
    _change(() => _isArchived = archives);
    if (!await _save()) {
      _say(_problem ?? '');
      return;
    }
    if (!mounted) {
      return;
    }
    if (!archives) {
      _say(tr('Note is back in the list', 'Catatan kembali ke daftar'));
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final controller = _controller;
    final id = _id!;
    Navigator.of(context).pop();
    showUndoBar(
      messenger,
      tr('Note archived', 'Catatan diarsipkan'),
      onUndo: () async {
        try {
          await controller.save({'is_archived': false}, id: id);
        } catch (error) {
          messenger.showSnackBar(
            SnackBar(content: Text(describeError(error))),
          );
        }
        await controller.load();
      },
    );
  }

  Widget _buildMenu() => PopupMenuButton<VoidCallback>(
    key: const Key('note_menu'),
    tooltip: tr('More', 'Lainnya'),
    icon: const Icon(LucideIcons.ellipsisVertical, size: 22),
    onSelected: (action) => action(),
    itemBuilder: (context) => [
      // The bar holds these while no field is written in.
      if (_writtenIn != null) ...[
        PopupMenuItem(
          key: const Key('note_menu_summarize'),
          value: _summarize,
          child: Text(tr('Summarize', 'Ringkas')),
        ),
        if (widget.onMakeCards != null)
          PopupMenuItem(
            key: const Key('note_menu_cards'),
            value: _makeCards,
            child: Text(tr('Make flash cards', 'Buat kartu hafalan')),
          ),
      ],
      PopupMenuItem(
        key: const Key('note_color'),
        value: _pickColor,
        child: Text(tr('Colour', 'Warna')),
      ),
      PopupMenuItem(
        key: const Key('note_archive'),
        value: _toggleArchive,
        child: Text(
          _isArchived
              ? tr('Bring back from archive', 'Keluarkan dari arsip')
              : tr('Archive', 'Arsipkan'),
        ),
      ),
      PopupMenuItem(
        key: const Key('note_delete'),
        value: _delete,
        child: Text(tr('Delete', 'Hapus')),
      ),
      // Without the group there is no header to hold the switch.
      if (_keepsTicked)
        CheckedPopupMenuItem(
          key: const Key('note_keep_ticked'),
          value: () => _keepTicked(false),
          checked: true,
          child: Text(
            tr('Keep ticked lines in their place', 'Biarkan di tempatnya'),
          ),
        ),
    ],
  );

  Future<void> _addPhoto() async {
    // The sheet takes the focus, so the place is noted before it opens.
    final at = _parts.indexWhere((part) => part.focus.hasFocus);
    final writtenIn = at < 0 ? null : _parts[at];
    final source = await showModalBottomSheet<VisionImageSource>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (source, icon, label) in [
              (
                VisionImageSource.camera,
                LucideIcons.camera,
                tr('Take a photo', 'Ambil foto'),
              ),
              (
                VisionImageSource.gallery,
                LucideIcons.image,
                tr('Choose from the gallery', 'Pilih dari galeri'),
              ),
            ])
              AppRow(
                key: Key('note_photo_${source.name}'),
                leading: Icon(icon, size: 22),
                title: label,
                onTap: () => Navigator.of(context).pop(source),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (source == null) {
      return;
    }
    setState(() => _isAddingPhoto = true);
    try {
      // The phone may close the app while the camera is open.
      await _save();
      final picture = await _picker.pickImage(source);
      if (picture == null) {
        return;
      }
      if (_id == null && !await _save(creates: true)) {
        throw VisionPickerException(_problem ?? '');
      }
      final photoId = await _controller.addPhoto(_id!, picture);
      _photoIds = [..._photoIds, photoId];
      if (mounted) {
        _placePhoto(photoId, writtenIn);
      }
    } catch (error) {
      _say(describeError(error));
    } finally {
      if (mounted) {
        setState(() => _isAddingPhoto = false);
      }
    }
  }

  /// Puts a new photo after the part that was written in, or else at the end,
  /// with an empty text after it to write on. An empty text becomes the photo.
  void _placePhoto(String photoId, _Part? writtenIn) {
    var index = writtenIn == null ? -1 : _parts.indexOf(writtenIn);
    if (index < 0) {
      index = _parts.length - 1;
    }
    final at = _parts[index];
    final goesOn = writtenIn?.focus.hasFocus ?? false;
    final photo = _Part(NotePart(text: photoId, kind: NoteLine.photo));
    late final _Part next;
    _change(() {
      if (at.kind == NoteLine.text && at.isBlank) {
        _parts[index] = photo;
        WidgetsBinding.instance.addPostFrameCallback((_) => at.dispose());
      } else {
        _parts.insert(++index, photo);
      }
      final after = index + 1 < _parts.length ? _parts[index + 1] : null;
      if (after != null && after.kind == NoteLine.text && after.isBlank) {
        next = after;
      } else {
        next = _Part(const NotePart(text: '', kind: NoteLine.text));
        _parts.insert(index + 1, next);
      }
    });
    if (goesOn) {
      next.focus.requestFocus();
    }
  }

  Future<void> _showPhoto(String photoId) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final isDeleted = await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => NotePhotoScreen(
          controller: _controller,
          noteId: _id!,
          photoId: photoId,
        ),
      ),
    );
    if (isDeleted == true && mounted) {
      _change(() {
        _photoIds = [
          for (final id in _photoIds)
            if (id != photoId) id,
        ];
        for (final part in [..._parts]) {
          if (part.isPhoto && part.text.text == photoId) {
            _drop(part);
          }
        }
      });
    }
  }

  /// Stores the note, so that the AI model gets what is on the screen. False
  /// when there is nothing to read.
  Future<bool> _isReadyForAi() async {
    if (_parts.every((part) => part.isPhoto || part.isBlank)) {
      _say(tr('There is no text yet', 'Belum ada teksnya'));
      return false;
    }
    if (!await _save()) {
      _say(_problem ?? '');
      return false;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    return mounted;
  }

  Future<void> _makeCards() async {
    if (await _isReadyForAi()) {
      widget.onMakeCards!(_id!, _name, _course);
    }
  }

  Future<void> _summarize() async {
    if (!await _isReadyForAi() || !mounted) {
      return;
    }
    final summary = await showNoteSummary(
      context,
      summarize: () => _controller.summarize(_id!),
      onOpenAiSettings: widget.onOpenAiSettings,
    );
    if (summary != null && mounted) {
      _change(() {
        final last = _parts.last;
        if (last.kind == NoteLine.text && last.isBlank) {
          last.text.text = summary;
        } else {
          _parts.add(
            _Part(NotePart(text: '\n$summary', kind: NoteLine.text)),
          );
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
      listenable: widget.tasksController,
      builder: (context, _) {
        final reminder = _id == null
            ? null
            : widget.tasksController.reminderOfNote(_id!);
        final canvas = noteTint(context, context.jarvis.bgCanvas, _color);
        return Scaffold(
          backgroundColor: canvas,
          appBar: SubPageBar(
            title: '',
            color: canvas,
            actions: !_isOpen
                ? const []
                : [
                    IconButton(
                      key: const Key('note_pin'),
                      tooltip: _isPinned
                          ? tr('Unpin', 'Lepas sematan')
                          : tr('Pin', 'Sematkan'),
                      isSelected: _isPinned,
                      color: _isPinned ? context.jarvis.brandAccent : null,
                      onPressed: () => _change(() => _isPinned = !_isPinned),
                      icon: const Icon(LucideIcons.pin, size: 22),
                    ),
                    IconButton(
                      key: const Key('note_remind'),
                      tooltip: tr('Remind me', 'Ingatkan'),
                      color: reminder == null
                          ? null
                          : context.jarvis.brandAccent,
                      onPressed: _remind,
                      icon: Icon(
                        reminder == null
                            ? LucideIcons.bell
                            : LucideIcons.bellRing,
                        size: 22,
                      ),
                    ),
                    _buildMenu(),
                    const SizedBox(width: 4),
                  ],
          ),
          body: SafeArea(
            top: false,
            child: _isOpen
                ? Column(
                    children: [
                      Expanded(child: _buildNote(context, reminder?.nextTime)),
                      if (_problem case final problem?)
                        _buildProblem(context, problem),
                      _buildBar(context),
                    ],
                  )
                : _buildOpening(context),
          ),
        );
      },
    ),
  );

  Widget _buildOpening(BuildContext context) => switch (_openError) {
    null => const Center(child: CircularProgressIndicator()),
    final error => ListView(
      padding: const EdgeInsets.all(16),
      children: [
        NoticeCard(
          icon: LucideIcons.circleAlert,
          hue: JarvisHue.red,
          title: tr('The note did not open', 'Catatan gagal dibuka'),
          subtitle: describeError(error),
          action: tr('Try again', 'Coba lagi'),
          actionKey: const Key('note_retry'),
          onAction: _load,
        ),
      ],
    ),
  };

  Widget _buildNote(BuildContext context, DateTime? reminder) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final shown = _open;
    final done = [
      for (final part in _parts)
        if (_isGrouped(part)) part,
    ];
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.list(
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Semantics(
                    button: true,
                    hint: tr('Change the category', 'Ganti kategori'),
                    child: InkWell(
                      key: const Key('note_course'),
                      onTap: _pickCourse,
                      borderRadius: BorderRadius.circular(JarvisRadii.badge),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minHeight: JarvisSpacing.minTouchTarget,
                          minWidth: JarvisSpacing.minTouchTarget,
                        ),
                        child: Center(
                          widthFactor: 1,
                          child: HueTag(noteCourse(_course), noteHue(_course)),
                        ),
                      ),
                    ),
                  ),
                  Text(
                    ' · ${formatShortDay(_createdAt.toLocal())}',
                    style: textTheme.bodySmall,
                  ),
                  // Without a dot in front, as it can start a line.
                  if (reminder != null) ...[
                    const SizedBox(width: 12),
                    Text(
                      '${tr('Reminder', 'Pengingat')} '
                      '${formatRelativeDateTime(reminder)}',
                      style: textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
              MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.4,
                child: _field(
                  key: const Key('note_title'),
                  controller: _title,
                  focus: _titleFocus,
                  hint: tr('Title', 'Judul'),
                  style: textTheme.headlineSmall?.copyWith(fontSize: 27),
                  isOneLine: true,
                  maxLength: 255,
                  onSubmitted: () {
                    final first = _parts.indexWhere(
                      (part) => !part.isPhoto && !_isFolded(part),
                    );
                    if (first < 0) {
                      _writeAtEnd();
                    } else {
                      _parts[first].focus.requestFocus();
                    }
                  },
                ),
              ),
              const SizedBox(height: 4),
            ],
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverReorderableList(
            itemCount: shown.length,
            onReorderStart: (_) =>
                FocusManager.instance.primaryFocus?.unfocus(),
            onReorderEnd: (_) => _hold(null),
            onReorder: (from, to) => _move(from, to > from ? to - 1 : to),
            proxyDecorator: (child, _, _) =>
                Material(color: tokens.bgSurfaceRaised, child: child),
            itemBuilder: (context, at) =>
                _buildPart(context, shown[at], at: at),
          ),
        ),
        if (done.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverList.list(
              children: [
                _buildDoneHeader(context, done.length),
                if (_showsDone)
                  for (final part in done) _buildPart(context, part),
              ],
            ),
          ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.list(
            children: [
              if (_isAddingPhoto)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: LinearProgressIndicator(
                    semanticsLabel: tr('Adding the photo', 'Menambah foto'),
                    color: tokens.brandAccent,
                  ),
                ),
            ],
          ),
        ),
        SliverFillRemaining(
          hasScrollBody: false,
          child: GestureDetector(
            key: const Key('note_end'),
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: _writeAtEnd,
            child: const SizedBox(height: 96),
          ),
        ),
      ],
    );
  }

  /// A part in its place [at] among those that can be moved, or else in the
  /// group of ticked lines.
  Widget _buildPart(BuildContext context, _Part part, {int? at}) {
    final index = _parts.indexOf(part);
    return Focus(
      key: ObjectKey(part),
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onKeyEvent: (_, event) => _keyPressed(part, event),
      child: switch (part.kind) {
        NoteLine.text => _buildText(context, part, index, at!),
        NoteLine.heading => _buildHeading(context, part, index, at!),
        NoteLine.photo => _buildPhoto(context, part, index, at!),
        _ => _buildItem(context, part, index, at),
      },
    );
  }

  Widget _buildDoneHeader(BuildContext context, int count) => Row(
    children: [
      Expanded(
        child: Semantics(
          button: true,
          expanded: _showsDone,
          child: InkWell(
            key: const Key('note_done_group'),
            onTap: () => setState(() => _showsDone = !_showsDone),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: JarvisSpacing.minTouchTarget,
              ),
              child: Row(
                children: [
                  Icon(
                    _showsDone
                        ? LucideIcons.chevronDown
                        : LucideIcons.chevronRight,
                    size: 18,
                    color: context.jarvis.textMuted,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '${tr('Done', 'Selesai')} ($count)',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      _buildTickedMenu(),
    ],
  );

  Widget _buildTickedMenu() => PopupMenuButton<bool>(
    key: const Key('note_ticked_menu'),
    tooltip: tr('Ticked lines', 'Baris yang dicentang'),
    icon: const Icon(LucideIcons.ellipsisVertical, size: 20),
    onSelected: _keepTicked,
    itemBuilder: (context) => [
      CheckedPopupMenuItem(
        key: const Key('note_keep_ticked'),
        value: !_keepsTicked,
        checked: _keepsTicked,
        child: Text(
          tr('Keep ticked lines in their place', 'Biarkan di tempatnya'),
        ),
      ),
    ],
  );

  Widget _field({
    required Key key,
    required TextEditingController controller,
    required FocusNode focus,
    required TextStyle? style,
    String? hint,
    bool isOneLine = false,
    int? maxLength,
    VoidCallback? onSubmitted,
    VoidCallback? onChanged,
    ValueChanged<String>? onBefore,
  }) => KeyedSubtree(
    // A line keeps its field, and with it the keyboard, when its kind changes.
    key: GlobalObjectKey(controller),
    child: TextField(
      key: key,
      controller: controller,
      focusNode: focus,
      maxLines: null,
      // Enter ends such a field instead of starting a new line in it.
      keyboardType: isOneLine ? TextInputType.text : TextInputType.multiline,
      textInputAction: isOneLine ? TextInputAction.next : TextInputAction.newline,
      textCapitalization: TextCapitalization.sentences,
      inputFormatters: [
        if (onBefore != null)
          TextInputFormatter.withFunction((old, value) {
            onBefore(old.text);
            return value;
          }),
        if (maxLength != null) ...[
          FilteringTextInputFormatter.deny('\n', replacementString: ' '),
          LengthLimitingTextInputFormatter(maxLength),
        ],
      ],
      style: style,
      decoration: InputDecoration(
        hintText: hint,
        filled: false,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 8),
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
      ),
      onChanged: (_) => (onChanged ?? _changed)(),
      onEditingComplete: isOneLine ? onSubmitted : null,
      ),
  );

  Widget _buildText(BuildContext context, _Part part, int index, int at) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: _field(
          key: Key('note_part_$index'),
          controller: part.text,
          focus: part.focus,
          hint: _parts.length == 1
              ? tr('Write here', 'Tulis di sini')
              : null,
          style: Theme.of(
            context,
          ).textTheme.bodyLarge?.copyWith(height: 1.6),
          onChanged: () => _textChanged(part),
          onBefore: (text) => part.was = text,
        ),
      ),
      if (_parts.length > 1 && !part.isBlank) _buildGrip(context, index, at),
    ],
  );

  Widget _buildHeading(
    BuildContext context,
    _Part part,
    int index,
    int at,
  ) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Semantics(
            header: true,
            child: _field(
              key: Key('note_part_$index'),
              controller: part.text,
              focus: part.focus,
              hint: tr('Heading', 'Judul bagian'),
              style: Theme.of(context).textTheme.titleSmall,
              onChanged: () => _lineChanged(part),
            ),
          ),
        ),
      ),
      _buildRemove(context, part, index, at),
    ],
  );

  /// The mark of a line of a list. A drag sideways moves the line in or out.
  Widget _buildMark(_Part part, int index, Widget child) {
    // A line can go in only below another one.
    final canIndent = part.indent == 0 && index > 0;
    return MergeSemantics(
      child: Semantics(
        customSemanticsActions: {
          if (canIndent)
            CustomSemanticsAction(label: tr('Indent', 'Menjorokkan')): () =>
                _setIndent(part, 1),
          if (part.indent > 0)
            CustomSemanticsAction(label: tr('Outdent', 'Ke tepi')): () =>
                _setIndent(part, 0),
        },
        child: GestureDetector(
          key: Key('note_mark_$index'),
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onHorizontalDragStart: (_) => _dragged = 0,
          onHorizontalDragUpdate: (details) => _dragged += details.delta.dx,
          onHorizontalDragEnd: (_) {
            if (_dragged > 24 && canIndent) {
              _setIndent(part, 1);
            } else if (_dragged < -24 && part.indent > 0) {
              _setIndent(part, 0);
            }
          },
          child: child,
        ),
      ),
    );
  }

  /// A line of a list: to tick, with a bullet or with a number.
  Widget _buildItem(BuildContext context, _Part part, int index, int? at) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final isDone = part.kind == NoteLine.done;
    final mark = switch (part.kind) {
      NoteLine.bullet => const Text('•'),
      NoteLine.number => FittedBox(
        fit: BoxFit.scaleDown,
        child: Text('${part.number}.'),
      ),
      _ => null,
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 28.0 * part.indent),
        // The mark starts at the margin of the page.
        Transform.translate(
          offset: const Offset(-13, 0),
          child: _buildMark(
            part,
            index,
            mark == null
                ? CircleButton(
                    key: Key('note_tick_$index'),
                    fill: isDone ? CircleFill.full : CircleFill.empty,
                    label: part.text.text,
                    onPressed: () => _change(
                      () => part.kind = isDone ? NoteLine.open : NoteLine.done,
                    ),
                  )
                : SizedBox.square(
                    dimension: JarvisSpacing.minTouchTarget,
                    child: Center(
                      child: DefaultTextStyle.merge(
                        style: textTheme.bodyLarge,
                        child: mark,
                      ),
                    ),
                  ),
          ),
        ),
        Expanded(
          child: Transform.translate(
            offset: const Offset(-13, 0),
            child: Padding(
              padding: const EdgeInsets.only(top: 5),
              child: TweenAnimationBuilder<Color?>(
                tween: ColorTween(
                  end: isDone ? tokens.textSecondary : tokens.textPrimary,
                ),
                duration: fadeDuration(context),
                curve: Curves.easeOutCubic,
                builder: (context, color, _) => _field(
                  key: Key('note_part_$index'),
                  controller: part.text,
                  focus: part.focus,
                  hint: switch (part.kind) {
                    NoteLine.bullet ||
                    NoteLine.number => tr('List item', 'Butir daftar'),
                    _ => tr('Line to tick', 'Baris centang'),
                  },
                  style: textTheme.bodyLarge?.copyWith(color: color),
                  onChanged: () => _lineChanged(part),
                ),
              ),
            ),
          ),
        ),
        _buildRemove(context, part, index, at),
      ],
    );
  }

  /// The line that is written in offers to go, the others to be moved.
  Widget _buildRemove(BuildContext context, _Part part, int index, int? at) =>
      ListenableBuilder(
        listenable: part.focus,
        builder: (context, _) => part.focus.hasFocus
            ? IconButton(
                key: Key('note_part_remove_$index'),
                tooltip: tr('Remove the line', 'Hapus baris'),
                onPressed: () => _removePart(part),
                icon: Icon(
                  LucideIcons.x,
                  size: 18,
                  color: context.jarvis.textMuted,
                ),
              )
            : at != null && _parts.length > 1
            ? _buildGrip(context, index, at)
            : const SizedBox.square(dimension: JarvisSpacing.minTouchTarget),
      );

  Widget _buildGrip(BuildContext context, int index, int at) =>
      ReorderableDragStartListener(
        key: Key('note_part_move_$index'),
        index: at,
        child: Semantics(
          label: tr('Change the order', 'Ubah urutan'),
          customSemanticsActions: {
            if (at > 0)
              CustomSemanticsAction(label: tr('Move up', 'Naikkan')): () =>
                  _move(at, at - 1),
            if (at < _open.length - 1)
              CustomSemanticsAction(label: tr('Move down', 'Turunkan')): () =>
                  _move(at, at + 1),
          },
          child: SizedBox.square(
            dimension: JarvisSpacing.minTouchTarget,
            child: Icon(
              LucideIcons.gripVertical,
              size: 18,
              color: context.jarvis.textMuted,
            ),
          ),
        ),
      );

  void _hold(_Part? part) {
    if (mounted && _held != part) {
      setState(() => _held = part);
    }
  }

  /// A photo in its place, with a strip below it to touch for writing there.
  Widget _buildPhoto(BuildContext context, _Part part, int index, int at) {
    final photoId = part.text.text;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Else nothing could be written above the first photo.
              if (index == 0)
                GestureDetector(
                  key: Key('note_above_photo_$photoId'),
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTap: () => _writeIn(0),
                  child: const SizedBox(height: 24),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  button: true,
                  image: true,
                  label: tr('Photo of the note', 'Foto catatan'),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(JarvisRadii.button),
                    child: SizedBox(
                      // Low while it is moved: the list can not take a tall
                      // part up past a line much lower than it is.
                      height: _held == part ? 40 : 170,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          NotePhoto(
                            controller: _controller,
                            noteId: _id!,
                            photoId: photoId,
                          ),
                          Material(
                            type: MaterialType.transparency,
                            child: InkWell(
                              key: Key('note_photo_$photoId'),
                              onTap: () => _showPhoto(photoId),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              GestureDetector(
                key: Key('note_below_photo_$photoId'),
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: () => _writeBelow(part),
                child: const SizedBox(height: 24),
              ),
            ],
          ),
        ),
        if (_parts.length > 1)
          // The height counts when the move starts, so it changes at the touch.
          Listener(
            onPointerDown: (_) => _hold(part),
            onPointerUp: (_) => _hold(null),
            onPointerCancel: (_) => _hold(null),
            child: _buildGrip(context, index, at),
          ),
      ],
    );
  }

  Widget _buildProblem(BuildContext context, String problem) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${tr('Not saved', 'Belum tersimpan')}. $problem',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.jarvis.semanticDanger,
              ),
            ),
          ),
          TextButton(
            key: const Key('note_save_again'),
            onPressed: _save,
            child: Text(tr('Try again', 'Coba lagi')),
          ),
        ],
      ),
    ),
  );

  Widget _buildBar(BuildContext context) => Material(
    color: noteTint(context, context.jarvis.bgSurface, _color),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: ListenableBuilder(
        listenable: Listenable.merge([
          for (final part in _parts)
            if (!part.isPhoto) part.focus,
        ]),
        builder: (context, _) => Row(
          children: [
            // While a field is written in, its words get the room of the
            // actions for the whole note, which the menu then holds.
            Expanded(
              child: _writtenIn == null ? _buildSummarize() : _buildFormats(),
            ),
            if (widget.onMakeCards != null && _writtenIn == null)
              IconButton(
                key: const Key('note_make_cards'),
                tooltip: tr('Make flash cards', 'Buat kartu hafalan'),
                onPressed: _makeCards,
                icon: const Icon(LucideIcons.layers, size: 22),
              ),
            IconButton(
              key: const Key('note_heading'),
              tooltip: tr('Heading', 'Judul bagian'),
              onPressed: _toggleHeading,
              icon: const Icon(LucideIcons.heading, size: 22),
            ),
            IconButton(
              key: const Key('note_add_tick'),
              tooltip: tr('Line to tick', 'Baris centang'),
              onPressed: _toggleTick,
              icon: const Icon(LucideIcons.listChecks, size: 22),
            ),
            IconButton(
              key: const Key('note_add_photo'),
              tooltip: tr('Add a photo', 'Tambah foto'),
              onPressed: _isAddingPhoto ? null : _addPhoto,
              icon: const Icon(LucideIcons.camera, size: 22),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _buildSummarize() => Align(
    alignment: AlignmentDirectional.centerStart,
    child: TextButton.icon(
      key: const Key('note_summarize'),
      onPressed: _summarize,
      icon: const Icon(LucideIcons.sparkles, size: 20),
      label: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(tr('Summarize', 'Ringkas')),
      ),
    ),
  );

  /// A touch here is a touch of the field, which keeps the cursor.
  Widget _buildFormats() => TextFieldTapRegion(
    child: Row(
      children: [
        for (final (mark, icon, label) in [
          (NoteMark.bold, LucideIcons.bold, tr('Bold', 'Tebal')),
          (NoteMark.italic, LucideIcons.italic, tr('Italic', 'Miring')),
          (
            NoteMark.strike,
            LucideIcons.strikethrough,
            tr('Strikethrough', 'Coret'),
          ),
        ])
          IconButton(
            key: Key('note_${mark.name}'),
            tooltip: label,
            onPressed: () => _format(mark),
            icon: Icon(icon, size: 22),
          ),
      ],
    ),
  );
}
