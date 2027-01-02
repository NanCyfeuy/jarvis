import '../../core/l10n.dart';
import '../../core/models/note_item.dart';
import '../../core/theme.dart';
import '../tasks/task_labels.dart';

/// The server takes no longer text.
const kMaxNoteLength = 100000;

final _tick = RegExp(r'^\s*[-*] \[([ xX])\](?: (.*))?$');

/// The place of a photo: a line that holds only its id.
final _photo = RegExp(r'^!\[photo\]\(([0-9A-Za-z-]+)\)$');

final _sign = RegExp(r'^(?:# |[^\S\n]*[-*] \[[ xX]\](?: |$))', multiLine: true);

enum NoteLine {
  text(''),
  heading('# '),
  open('- [ ] '),
  done('- [x] '),

  /// A photo. The text of its part is the id.
  photo('');

  const NoteLine(this.sign);

  /// How a line of this kind starts in the stored text.
  final String sign;

  bool get isTick => this == open || this == done;
}

/// Part of the text of a note: some lines of text, or one line of another kind.
typedef NotePart = ({String text, NoteLine kind});

/// Splits the text of a note. There is always at least one part. Without
/// [photos] the line of a photo is text, as it is where the user types it.
List<NotePart> splitNote(String body, {bool photos = true}) {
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
    final photo = photos ? _photo.firstMatch(line) : null;
    if (photo != null) {
      endText();
      parts.add((text: photo[1]!, kind: NoteLine.photo));
    } else if (tick != null) {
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

/// The parts of a note with one place for each of its photos. The line of a
/// photo that is gone, or that has a place already, is left out. A photo
/// without a line, as in an older note, comes at the end.
List<NotePart> splitNoteWithPhotos(String body, List<String> photoIds) {
  final unplaced = {...photoIds};
  final lines = body.split('\n').where((line) {
    final id = _photo.firstMatch(line)?[1];
    return id == null || unplaced.remove(id);
  });
  return [
    ...splitNote(lines.join('\n')),
    for (final id in unplaced) (text: id, kind: NoteLine.photo),
  ];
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
      kind == NoteLine.photo ? '![photo]($text)' : '${kind.sign}$text',
  ].join('\n');
}

String noteName(NoteItem note) =>
    note.name.isEmpty ? tr('Untitled', 'Tanpa judul') : note.name;

/// A note without a course is one of the user's own.
String noteCourse(String? course) => course ?? tr('Personal', 'Pribadi');

JarvisHue noteHue(String? course) =>
    course == null ? JarvisHue.violet : courseHue(course);
