import 'package:flutter/material.dart';

import 'core/network/jarvis_api_client.dart';
import 'core/storage/token_storage.dart';
import 'core/theme.dart';
import 'features/auth/auth_controller.dart';
import 'features/auth/auth_gate_screen.dart';
import 'features/shell/jarvis_shell.dart';

void main() {
  runApp(const JarvisApp());
}

class JarvisApp extends StatefulWidget {
  const JarvisApp({super.key, this.authController, this.themeMode});

  final AuthController? authController;
  final ThemeMode? themeMode;

  @override
  State<JarvisApp> createState() => _JarvisAppState();
}

class _JarvisAppState extends State<JarvisApp> {
  late AuthController _controller;
  JarvisApiClient? _ownedApiClient;
  bool _ownsController = false;

  @override
  void initState() {
    super.initState();
    _initController();
    if (_controller.phase == AuthPhase.checking) {
      _controller.bootstrap();
    }
  }

  void _initController() {
    if (widget.authController != null) {
      _controller = widget.authController!;
      _ownsController = false;
      _ownedApiClient = null;
      return;
    }

    final storage = SecureTokenStorage();
    late final AuthController controller;
    final apiClient = JarvisApiClient(
      storage: storage,
      onSessionExpired: () => controller.handleSessionExpired(),
    );
    controller = AuthController(apiClient: apiClient, storage: storage);
    _controller = controller;
    _ownedApiClient = apiClient;
    _ownsController = true;
  }

  @override
  void didUpdateWidget(covariant JarvisApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.authController != widget.authController) {
      if (_ownsController) {
        _controller.dispose();
        _ownedApiClient?.close();
      }
      _initController();
      if (_controller.phase == AuthPhase.checking) {
        _controller.bootstrap();
      }
    }
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
      _ownedApiClient?.close();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final effectiveThemeMode = widget.themeMode ?? _controller.themeMode;
        return MaterialApp(
          title: 'JARVIS',
          debugShowCheckedModeBanner: false,
          theme: JarvisTheme.light(),
          darkTheme: JarvisTheme.dark(),
          themeMode: effectiveThemeMode,
          home: switch (_controller.phase) {
            AuthPhase.checking => const _BootstrapLoadingView(),
            AuthPhase.unauthenticated => AuthGateScreen(
              controller: _controller,
            ),
            AuthPhase.authenticated => JarvisShell(authController: _controller),
          },
        );
      },
    );
  }
}

class _BootstrapLoadingView extends StatelessWidget {
  const _BootstrapLoadingView();

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return Scaffold(
      backgroundColor: tokens.bgCanvas,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: tokens.brandAccentContainer,
                borderRadius: BorderRadius.circular(JarvisRadii.card),
                border: Border.all(color: tokens.brandAccent),
              ),
              child: Icon(
                Icons.shield_outlined,
                color: tokens.brandAccent,
                size: 26,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: tokens.brandAccent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
