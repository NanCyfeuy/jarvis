import 'package:flutter/material.dart';

import '../../core/theme.dart';

// A mark starts a word and ends one, so that 2*3*4 and *.txt stay as they are.
// The server reads the marks by the same rules.
const _before = r'(?<![^\s(\[{"' "'" r'“‘—–\-*~])';
const _after =
    r'(?=$|[\s)\]}"' "'" r'”’—–\-*~]|[.,;:!?…]+(?:$|[\s)\]}"' "'" r'”’*~]))';
final _marks = RegExp(
  '$_before(?:'
  r'\*\*(?![\s/]|\.\w)(.+?)(?<![\s/])\*\*(?!\*)'
  r'|~~(?![\s/]|\.\w)(.+?)(?<![\s/])~~(?!~)'
  r'|(?<!\*)\*(?![\s*/]|\.\w)(.+?)(?<![\s*/])\*(?!\*)'
  ')$_after',
);

/// The marks of bold, italic and struck through words.
enum NoteMark {
  bold('**'),
  strike('~~'),
  italic('*');

  const NoteMark(this.sign);

  final String sign;
}

/// A marked piece of a text, from its first mark to behind its last.
typedef MarkSpan = ({NoteMark mark, int start, int end});

/// All marked pieces of [text], also those inside others.
List<MarkSpan> findMarks(String text) {
  final found = <MarkSpan>[];
  void search(String part, int offset) {
    for (final match in _marks.allMatches(part)) {
      for (final (index, mark) in NoteMark.values.indexed) {
        if (match[index + 1] case final inner?) {
          final start = offset + match.start;
          found.add((mark: mark, start: start, end: offset + match.end));
          search(inner, start + mark.sign.length);
        }
      }
    }
  }

  search(text, 0);
  return found;
}

/// The text without its marks.
String plainMarks(String text) => text.replaceAllMapped(
  _marks,
  (match) => plainMarks(match[1] ?? match[2] ?? match[3]!),
);

final _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);
final _space = RegExp(r'\s');
const _punctuation = '.,;:!?()[]{}"\'*~';

/// Puts [mark] around the selected words, or the word at the cursor, and takes
/// it away when it is there. The cursor stays at its letter.
TextEditingValue toggleMark(TextEditingValue value, NoteMark mark) {
  final text = value.text;
  final selection = value.selection;
  if (!selection.isValid) {
    return value;
  }
  var start = selection.start;
  var end = selection.end;
  final spans = [
    for (final span in findMarks(text))
      if (span.mark == mark) span,
  ];
  final around = spans
      .where((span) => span.start <= start && end <= span.end)
      .lastOrNull;
  final length = mark.sign.length;
  if (around != null) {
    return _without(value, [around], length);
  }

  if (selection.isCollapsed) {
    final cursor = start;
    while (start > 0 && !_space.hasMatch(text[start - 1])) {
      start--;
    }
    while (end < text.length && !_space.hasMatch(text[end])) {
      end++;
    }
    while (start < end && _punctuation.contains(text[start])) {
      start++;
    }
    while (end > start && _punctuation.contains(text[end - 1])) {
      end--;
    }
    // Between marks with no word, the cursor stays where it is.
    if (start == end) {
      start = end = cursor;
    }
  } else {
    // Marks count only around whole words.
    bool isLetter(int at) => _letter.hasMatch(text[at]);
    while (start > 0 && isLetter(start - 1) && isLetter(start)) {
      start--;
    }
    while (end < text.length && isLetter(end - 1) && isLetter(end)) {
      end++;
    }
  }

  // Marks that are typed but not read as marks go too.
  final sign = mark.sign;
  final isAlone =
      mark != NoteMark.italic ||
      (!text.substring(0, start).endsWith('**') &&
          !text.substring(end).startsWith('**'));
  if (isAlone &&
      text.substring(0, start).endsWith(sign) &&
      text.substring(end).startsWith(sign)) {
    return _without(value, [
      (mark: mark, start: start - length, end: end + length),
    ], length);
  }
  final inside = [
    for (final span in spans)
      if (span.start >= start && span.end <= end) span,
  ];
  if (inside.isNotEmpty) {
    // The selection holds marked words: all of it gets one mark instead.
    final cut = _without(
      value.copyWith(
        selection: TextSelection(baseOffset: start, extentOffset: end),
      ),
      inside,
      length,
    );
    return toggleMark(cut, mark);
  }

  // A mark ends with its line, so each line gets its own.
  final pieces = <(int, int)>[];
  var at = start;
  for (final line in text.substring(start, end).split('\n')) {
    final from = at + line.length - line.trimLeft().length;
    final to = at + line.trimRight().length;
    if (from < to) {
      pieces.add((from, to));
    }
    at += line.length + 1;
  }
  if (pieces.isEmpty) {
    // Nothing to wrap: the cursor waits between the marks.
    return TextEditingValue(
      text: text.replaceRange(start, end, '$sign$sign'),
      selection: TextSelection.collapsed(offset: start + length),
    );
  }
  var result = text;
  for (final (from, to) in pieces.reversed) {
    result = result.replaceRange(to, to, sign).replaceRange(from, from, sign);
  }
  int moved(int offset) {
    var shift = 0;
    for (final (from, to) in pieces) {
      // The selection ends up inside the marks.
      if (offset >= from) {
        shift += length;
      }
      if (offset > to) {
        shift += length;
      }
    }
    return offset + shift;
  }

  return TextEditingValue(
    text: result,
    selection: TextSelection(
      baseOffset: moved(selection.isCollapsed ? selection.start : start),
      extentOffset: moved(selection.isCollapsed ? selection.end : end),
    ),
  );
}

/// [value] without the marks of [spans].
TextEditingValue _without(
  TextEditingValue value,
  List<MarkSpan> spans,
  int length,
) {
  final cuts = [
    for (final span in spans) ...[span.start, span.end - length],
  ]..sort();
  var text = value.text;
  for (final cut in cuts.reversed) {
    text = text.replaceRange(cut, cut + length, '');
  }
  int moved(int offset) =>
      offset -
      cuts.fold(0, (sum, cut) => sum + (offset - cut).clamp(0, length));
  return TextEditingValue(
    text: text,
    selection: TextSelection(
      baseOffset: moved(value.selection.baseOffset),
      extentOffset: moved(value.selection.extentOffset),
    ),
  );
}

/// A field that shows bold, italic and struck through words as such while they
/// are written. Their marks stay, muted.
class MarkedTextController extends TextEditingController {
  MarkedTextController({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final spans = findMarks(text);
    if (spans.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    // What each place of the text has, as bits.
    const muted = 8, composing = 16;
    final looks = List.filled(text.length, 0);
    void add(int start, int end, int bit) {
      for (var i = start; i < end; i++) {
        looks[i] |= bit;
      }
    }

    for (final span in spans) {
      final length = span.mark.sign.length;
      add(span.start + length, span.end - length, 1 << span.mark.index);
      add(span.start, span.start + length, muted);
      add(span.end - length, span.end, muted);
    }
    // The word the keyboard still works on keeps its underline.
    if (withComposing && value.isComposingRangeValid) {
      add(value.composing.start, value.composing.end, composing);
    }
    final grey = context.jarvis.textMuted;
    TextStyle styleOf(int look) => TextStyle(
      fontWeight: look & (1 << NoteMark.bold.index) != 0
          ? FontWeight.w700
          : null,
      fontStyle: look & (1 << NoteMark.italic.index) != 0
          ? FontStyle.italic
          : null,
      color: look & muted != 0 ? grey : null,
      decoration: TextDecoration.combine([
        if (look & muted == 0 && look & (1 << NoteMark.strike.index) != 0)
          TextDecoration.lineThrough,
        if (look & composing != 0) TextDecoration.underline,
      ]),
    );
    final children = <TextSpan>[];
    var start = 0;
    for (var i = 1; i <= text.length; i++) {
      if (i == text.length || looks[i] != looks[start]) {
        children.add(
          TextSpan(
            text: text.substring(start, i),
            style: styleOf(looks[start]),
          ),
        );
        start = i;
      }
    }
    return TextSpan(style: style, children: children);
  }
}
