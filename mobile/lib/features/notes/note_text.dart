import '../../core/l10n.dart';
import '../../core/models/note_item.dart';
import '../../core/theme.dart';
import '../tasks/task_labels.dart';

/// The server takes no longer text.
const kMaxNoteLength = 100000;

final _tick = RegExp(r'^\s*[-*] \[([ xX])\](?: (.*))?$');

final _sign = RegExp(r'^(?:# |[^\S\n]*[-*] \[[ xX]\](?: |$))', multiLine: true);

enum NoteLine {
  text(''),
  heading('# '),
  open('- [ ] '),
  done('- [x] ');

  const NoteLine(this.sign);

  /// How a line of this kind starts in the stored text.
  final String sign;

  bool get isTick => this == open || this == done;
}

/// Part of the text of a note: some lines of text, or one line of another kind.
typedef NotePart = ({String text, NoteLine kind});

/// Splits the text of a note. There is always at least one part.
List<NotePart> splitNote(String body) {
  final parts = <NotePart>[];
  final lines = <String>[];
  void endText() {
    if (lines.isNotEmpty) {
      parts.add((text: lines.join('\n'), kind: NoteLine.text));
      lines.clear();
    }
  }

  for (final line in body.split('\n')) {
    final tick = _tick.firstMatch(line);
    if (tick != null) {
      endText();
      parts.add((
        text: tick[2] ?? '',
        kind: tick[1] == ' ' ? NoteLine.open : NoteLine.done,
      ));
    } else if (line.startsWith(NoteLine.heading.sign)) {
      endText();
      parts.add((
        text: line.substring(NoteLine.heading.sign.length),
        kind: NoteLine.heading,
      ));
    } else {
      lines.add(line);
    }
  }
  endText();
  return parts;
}

/// Whether [text] has a line that is more than text. It is asked at every
/// letter, also in a long note.
bool hasSigns(String text) => _sign.hasMatch(text);

/// The other way round. An empty part at the end, which is there only to be
/// written in, leaves nothing.
String joinNote(List<NotePart> parts) {
  final hasOpenEnd =
      parts.length > 1 &&
      parts.last.kind == NoteLine.text &&
      parts.last.text.isEmpty;
  return [
    for (final (:text, :kind) in parts.take(
      parts.length - (hasOpenEnd ? 1 : 0),
    ))
      '${kind.sign}$text',
  ].join('\n');
}

String noteName(NoteItem note) =>
    note.name.isEmpty ? tr('Untitled', 'Tanpa judul') : note.name;

/// A note without a course is one of the user's own.
String noteCourse(String? course) => course ?? tr('Personal', 'Pribadi');

JarvisHue noteHue(String? course) =>
    course == null ? JarvisHue.violet : courseHue(course);
