import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'storage/token_storage.dart';

/// The product. It stands where the user has to find the app under this name:
/// in the settings of the phone, on the home screen, in files and on servers.
const String kAppName = 'JARVIS';

/// Counted in code points, as on the server.
const int kMaxNameLength = 24;

/// The name that the user gave to the assistant.
final ValueNotifier<String> chosenAssistantName = ValueNotifier<String>(
  kAppName,
);

String get assistantName => chosenAssistantName.value;

/// Reads the chosen name. Every isolate that shows a text calls this first.
Future<void> loadAssistantName(TokenStorage storage) async {
  try {
    chosenAssistantName.value = await storage.readAssistantName() ?? kAppName;
  } catch (_) {
    chosenAssistantName.value = kAppName;
  }
}

/// Uses [name] from now on, also in notifications while the app is closed. Null
/// gives the default back.
Future<void> useAssistantName(TokenStorage storage, String? name) async {
  chosenAssistantName.value = name ?? kAppName;
  if (await storage.readAssistantName() != name) {
    await storage.writeAssistantName(name);
  }
}

final _invisible = RegExp(
  r'(?![\u200c\u200d])[\p{Cc}\p{Cf}\p{Cs}\p{Co}]',
  unicode: true,
);
final _visible = RegExp(r'[^\p{M}\p{Z}\u200c\u200d]', unicode: true);

/// The name as the server keeps it: one line without control characters, or null
/// when nothing in it can be seen.
String? cleanName(String text) {
  final name = text
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(_invisible, '')
      .trim();
  return _visible.hasMatch(name) ? name : null;
}

/// Stops at [kMaxNameLength] without cutting an emoji into pieces.
class NameLengthFormatter extends TextInputFormatter {
  const NameLengthFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.runes.length <= kMaxNameLength) {
      return newValue;
    }
    if (oldValue.text.runes.length == kMaxNameLength) {
      return oldValue;
    }
    final kept = StringBuffer();
    var length = 0;
    for (final character in newValue.text.characters) {
      length += character.runes.length;
      if (length > kMaxNameLength) {
        break;
      }
      kept.write(character);
    }
    return TextEditingValue(
      text: '$kept',
      selection: TextSelection.collapsed(offset: kept.length),
    );
  }
}
