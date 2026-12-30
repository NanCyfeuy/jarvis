import '../../core/l10n.dart';
import '../../core/models/note_item.dart';
import '../../core/theme.dart';
import '../tasks/task_labels.dart';

/// The server takes no longer text.
const kMaxNoteLength = 100000;

final _tick = RegExp(r'^\s*[-*] \[([ xX])\](?: (.*))?$');

/// Part of the text of a note: some lines of text, or one line to tick.
typedef NotePart = ({String text, bool? isDone});

/// Splits the text of a note. There is always at least one part.
List<NotePart> splitNote(String body) {
  final parts = <NotePart>[];
  final lines = <String>[];
  void endText() {
    if (lines.isNotEmpty) {
      parts.add((text: lines.join('\n'), isDone: null));
      lines.clear();
    }
  }

  for (final line in body.split('\n')) {
    final tick = _tick.firstMatch(line);
    if (tick == null) {
      lines.add(line);
    } else {
      endText();
      parts.add((text: tick[2] ?? '', isDone: tick[1] != ' '));
    }
  }
  endText();
  return parts;
}

/// The other way round. An empty part at the end, which is there only to be
/// written in, leaves nothing.
String joinNote(List<NotePart> parts) {
  final hasOpenEnd =
      parts.length > 1 && parts.last.isDone == null && parts.last.text.isEmpty;
  return [
    for (final (:text, :isDone) in parts.take(
      parts.length - (hasOpenEnd ? 1 : 0),
    ))
      switch (isDone) {
        null => text,
        true => '- [x] $text',
        false => '- [ ] $text',
      },
  ].join('\n');
}

String noteName(NoteItem note) =>
    note.name.isEmpty ? tr('Untitled', 'Tanpa judul') : note.name;

/// A note without a course is one of the user's own.
String noteCourse(String? course) => course ?? tr('Personal', 'Pribadi');

JarvisHue noteHue(String? course) =>
    course == null ? JarvisHue.violet : courseHue(course);
