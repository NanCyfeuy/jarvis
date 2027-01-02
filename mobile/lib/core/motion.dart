import 'package:flutter/widgets.dart';

/// How much the app moves. [little] keeps fades, colours and rings.
enum MotionLevel { full, little, off }

/// What the user chose on this phone.
final ValueNotifier<MotionLevel> appMotion = ValueNotifier<MotionLevel>(
  MotionLevel.full,
);

/// The motion for [context]. A phone that asks for no animations wins.
MotionLevel motionOf(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? MotionLevel.off
    : appMotion.value;

/// For what slides, grows or draws itself: only with full motion.
Duration moveDuration(BuildContext context, [int milliseconds = 240]) =>
    motionOf(context) == MotionLevel.full
    ? Duration(milliseconds: milliseconds)
    : Duration.zero;

/// For fades, colours and rings: also with little motion.
Duration fadeDuration(BuildContext context, [int milliseconds = 240]) =>
    motionOf(context) == MotionLevel.off
    ? Duration.zero
    : Duration(milliseconds: milliseconds);
