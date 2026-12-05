import 'dart:convert';

import 'api_models.dart';

Stream<SseEvent> parseSseStream(Stream<List<int>> byteStream) async* {
  String? currentEvent;
  final dataLines = <String>[];

  SseEvent buildEvent() {
    final rawData = dataLines.join('\n');
    Map<String, dynamic> parsed;
    try {
      final decoded = jsonDecode(rawData);
      if (decoded is Map<String, dynamic>) {
        parsed = decoded;
      } else {
        parsed = <String, dynamic>{'raw': rawData};
      }
    } on FormatException {
      parsed = <String, dynamic>{'raw': rawData};
    }
    final name = currentEvent;
    final eventName = (name == null || name.isEmpty) ? 'message' : name;
    return SseEvent(event: eventName, data: parsed, rawData: rawData);
  }

  final lines = utf8.decoder
      .bind(byteStream)
      .transform(const LineSplitter());

  await for (final line in lines) {
    if (line.isEmpty) {
      if (dataLines.isNotEmpty) {
        yield buildEvent();
        dataLines.clear();
      }
      currentEvent = null;
      continue;
    }

    if (line.startsWith(':')) {
      continue;
    }

    final colonIndex = line.indexOf(':');
    late final String field;
    late String value;
    if (colonIndex == -1) {
      field = line;
      value = '';
    } else {
      field = line.substring(0, colonIndex);
      value = line.substring(colonIndex + 1);
      if (value.startsWith(' ')) {
        value = value.substring(1);
      }
    }

    if (field == 'event') {
      currentEvent = value;
    } else if (field == 'data') {
      dataLines.add(value);
    }
  }

  if (dataLines.isNotEmpty) {
    yield buildEvent();
  }
}
