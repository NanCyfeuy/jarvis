import 'package:flutter/foundation.dart';

import '../../core/l10n.dart';
import '../../core/models/note_item.dart';
import '../../core/theme.dart';
import '../tasks/task_labels.dart';

/// The server takes no longer text.
const kMaxNoteLength = 100000;

final _tick = RegExp(r'^(\s*)[-*] \[([ xX])\](?: (.*))?$');

/// A bullet or a numbered line, at the margin or one level in.
final _list = RegExp(r'^(  )?(?:-|(\d{1,3})\.) (.*)$');

/// The place of a photo: a line that holds only its id.
final _photo = RegExp(r'^!\[photo\]\(([0-9A-Za-z-]+)\)$');

final _sign = RegExp(
  r'^(?:# |(?:  )?(?:- |\d{1,3}\. )|[^\S\n]*[-*] \[[ xX]\](?: |$))',
  multiLine: true,
);

enum NoteLine {
  text(''),
  heading('# '),
  bullet('- '),

  /// Its sign is counted, see [countNumbers].
  number('1. '),
  open('- [ ] '),
  done('- [x] '),

  /// A photo. The text of its part is the id.
  photo('');

  const NoteLine(this.sign);

  /// How a line of this kind starts in the stored text.
  final String sign;

  bool get isTick => this == open || this == done;

  /// A line of a list, which can be one level in.
  bool get isItem => isTick || this == bullet || this == number;
}

/// Part of the text of a note: some lines of text, or one line of another kind.
@immutable
class NotePart {
  const NotePart({
    required this.text,
    required this.kind,
    this.indent = 0,
    this.number = 1,
  });

  final String text;
  final NoteLine kind;

  /// 1 for a line of a list that is one level in.
  final int indent;

  /// What a numbered line says. It counts only for the first of a run.
  final int number;

  @override
  bool operator ==(Object other) =>
      other is NotePart &&
      other.text == text &&
      other.kind == kind &&
      other.indent == indent &&
      other.number == number;

  @override
  int get hashCode => Object.hash(text, kind, indent, number);

  @override
  String toString() => 'NotePart($kind, $indent, $number, $text)';
}

/// The number each part shows, 0 for those without one. A run starts at the
/// number of its first line, and any other line of its level ends it.
List<int> countNumbers(List<NotePart> parts) {
  final next = <int?>[null, null];
  return [
    for (final part in parts)
      () {
        if (part.indent == 0) {
          next[1] = null;
        }
        if (part.kind != NoteLine.number) {
          next[part.indent] = null;
          return 0;
        }
        final number = next[part.indent] ?? part.number;
        next[part.indent] = number + 1;
        return number;
      }(),
  ];
}

/// Splits the text of a note. There is always at least one part. Without
/// [photos] the line of a photo is text, as it is where the user types it.
/// The lines in [asText] are text although they start with a sign.
List<NotePart> splitNote(
  String body, {
  bool photos = true,
  Set<int> asText = const {},
}) {
  final parts = <NotePart>[];
  final lines = <String>[];
  void endText() {
    if (lines.isNotEmpty) {
      parts.add(NotePart(text: lines.join('\n'), kind: NoteLine.text));
      lines.clear();
    }
  }

  for (final (at, line) in body.split('\n').indexed) {
    final isText = asText.contains(at);
    final tick = isText ? null : _tick.firstMatch(line);
    final list = isText ? null : _list.firstMatch(line);
    final photo = photos ? _photo.firstMatch(line) : null;
    if (photo != null) {
      endText();
      parts.add(NotePart(text: photo[1]!, kind: NoteLine.photo));
    } else if (tick != null) {
      endText();
      parts.add(
        NotePart(
          text: tick[3] ?? '',
          kind: tick[2] == ' ' ? NoteLine.open : NoteLine.done,
          indent: tick[1]!.length < 2 ? 0 : 1,
        ),
      );
    } else if (list != null) {
      endText();
      parts.add(
        NotePart(
          text: list[3]!,
          kind: list[2] == null ? NoteLine.bullet : NoteLine.number,
          indent: list[1] == null ? 0 : 1,
          number: int.parse(list[2] ?? '1'),
        ),
      );
    } else if (!isText && line.startsWith(NoteLine.heading.sign)) {
      endText();
      parts.add(
        NotePart(
          text: line.substring(NoteLine.heading.sign.length),
          kind: NoteLine.heading,
        ),
      );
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
    for (final id in unplaced) NotePart(text: id, kind: NoteLine.photo),
  ];
}

/// Whether [text] has a line that is more than text. It is asked at every
/// letter, also in a long note.
bool hasSigns(String text) => _sign.hasMatch(text);

/// The sign at the start of [line], or null.
String? signOf(String line) => _sign.stringMatch(line);

/// The lines of [text] whose sign was already in [was], the text before the
/// last change. A field holds such a line only when the user wants it as text.
Set<int> keptSigns(String was, String text) {
  final old = was.split('\n');
  final lines = text.split('\n');
  var head = 0;
  while (head < old.length && head < lines.length && old[head] == lines[head]) {
    head++;
  }
  var tail = 0;
  while (tail < old.length - head &&
      tail < lines.length - head &&
      old[old.length - 1 - tail] == lines[lines.length - 1 - tail]) {
    tail++;
  }
  return {
    for (final (at, line) in lines.indexed)
      if (signOf(line) case final sign?)
        if (at < head ||
            at >= lines.length - tail ||
            (at < old.length - tail && signOf(old[at]) == sign))
          at,
  };
}

/// The other way round. An empty part at the end, which is there only to be
/// written in, leaves nothing.
String joinNote(List<NotePart> parts) {
  final hasOpenEnd =
      parts.length > 1 &&
      parts.last.kind == NoteLine.text &&
      parts.last.text.isEmpty;
  final numbers = countNumbers(parts);
  return [
    for (final (at, part)
        in parts.take(parts.length - (hasOpenEnd ? 1 : 0)).indexed)
      switch (part.kind) {
        NoteLine.photo => '![photo](${part.text})',
        NoteLine.number =>
          '${'  ' * part.indent}${numbers[at]}. ${part.text}',
        _ => '${'  ' * part.indent}${part.kind.sign}${part.text}',
      },
  ].join('\n');
}

String noteName(NoteItem note) =>
    note.name.isEmpty ? tr('Untitled', 'Tanpa judul') : note.name;

/// A note without a course is one of the user's own.
String noteCourse(String? course) => course ?? tr('Personal', 'Pribadi');

JarvisHue noteHue(String? course) =>
    course == null ? JarvisHue.violet : courseHue(course);
