import 'package:flutter/widgets.dart';

/// Lets a text field go when a page, sheet or dialog opens over it.
///
/// Otherwise the field gets the focus back on return, and the keyboard rises
/// over what the user came back to.
class KeyboardObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final focus = FocusManager.instance.primaryFocus;
    final isTextField =
        focus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;
    if (previousRoute != null && isTextField) {
      focus!.unfocus();
    }
  }
}
