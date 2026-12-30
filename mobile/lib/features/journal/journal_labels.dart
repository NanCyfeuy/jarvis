import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';

Color moodColor(BuildContext context, int mood) => switch (mood) {
  5 => JarvisHue.green,
  4 => JarvisHue.blue,
  3 => JarvisHue.violet,
  2 => JarvisHue.orange,
  _ => JarvisHue.red,
}.foreground(context);

/// `2 habits, 3 tasks done`, or null when nothing was.
String? describeDone(int habits, int tasks) {
  final parts = [
    if (habits > 0)
      tr('$habits ${habits == 1 ? 'habit' : 'habits'}', '$habits kebiasaan'),
    if (tasks > 0)
      tr('$tasks ${tasks == 1 ? 'task' : 'tasks'}', '$tasks tugas'),
  ];
  return parts.isEmpty
      ? null
      : tr('${parts.join(', ')} done', '${parts.join(', ')} selesai');
}

String goodDays(int count) =>
    tr('$count good ${count == 1 ? 'day' : 'days'}', '$count hari baik');
