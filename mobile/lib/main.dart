import 'package:flutter/material.dart';

import 'core/theme.dart';
import 'features/shell/jarvis_shell.dart';

void main() {
  runApp(const JarvisApp());
}

class JarvisApp extends StatelessWidget {
  const JarvisApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'JARVIS',
      debugShowCheckedModeBanner: false,
      theme: JarvisTheme.light(),
      darkTheme: JarvisTheme.dark(),
      themeMode: ThemeMode.system,
      home: const JarvisShell(),
    );
  }
}
