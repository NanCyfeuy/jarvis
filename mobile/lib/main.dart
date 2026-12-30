import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/background/proactive_sync_service.dart';
import 'core/device/quick_voice_device.dart';
import 'core/l10n.dart';
import 'core/network/jarvis_api_client.dart';
import 'core/storage/token_storage.dart';
import 'core/theme.dart';
import 'core/utils/keyboard_observer.dart';
import 'core/voice/voice_service.dart';
import 'features/auth/auth_controller.dart';
import 'features/auth/auth_gate_screen.dart';
import 'features/quick_voice/quick_voice_controller.dart';
import 'features/quick_voice/quick_voice_sheet.dart';
import 'features/shell/jarvis_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Geist',
    ], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  await loadAppLanguage(SecureTokenStorage());
  unawaited(
    WorkmanagerBackgroundSyncScheduler().initialize().catchError((_) {}),
  );
  runApp(const JarvisApp());
}

class JarvisApp extends StatefulWidget {
  const JarvisApp({
    super.key,
    this.authController,
    this.themeMode,
    this.voiceService,
  });

  final AuthController? authController;
  final ThemeMode? themeMode;
  final VoiceInteractionService? voiceService;

  @override
  State<JarvisApp> createState() => _JarvisAppState();
}

class _JarvisAppState extends State<JarvisApp> {
  late AuthController _controller;
  JarvisApiClient? _ownedApiClient;
  bool _ownsController = false;
  late final AppLifecycleListener _lifecycle;

  // Shared by the chat and quick voice, because the phone has one recognizer.
  late final VoiceInteractionService _voice =
      widget.voiceService ?? DeviceVoiceInteractionService();
  final GlobalKey<NavigatorState> _navigator = GlobalKey<NavigatorState>();
  final _keyboard = KeyboardObserver();
  final QuickVoiceDevice _quickVoiceDevice = const QuickVoiceDevice();
  QuickVoiceHost? _quickVoiceHost;
  QuickVoiceController? _quickVoice;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () => _controller.prepareForBackground(),
      onShow: () {
        _controller.clearRoutineAlerts();
        _controller.autoBackup.resume();
      },
    );
    appLanguage.addListener(_showLanguage);
    _initController();
    _controller.addListener(_checkQuickVoice);
    if (_controller.phase == AuthPhase.checking) {
      _controller.bootstrap();
    }
    _quickVoiceDevice.listen(
      // The navigator exists after the first frame.
      () => WidgetsBinding.instance
        ..addPostFrameCallback((_) => _startQuickVoice())
        ..ensureVisualUpdate(),
    );
  }

  /// Listens in a sheet above whatever the app shows, also while it starts.
  Future<void> _startQuickVoice() async {
    final running = _quickVoice;
    if (running != null) {
      await running.listen();
      return;
    }
    final context = _navigator.currentContext;
    if (!mounted ||
        context == null ||
        _controller.phase == AuthPhase.unauthenticated) {
      return;
    }
    final quickVoice = QuickVoiceController(
      voice: _voice,
      readLanguage: _controller.apiClient.storage.readLanguage,
    )..setHost(_quickVoiceHost);
    _quickVoice = quickVoice;
    quickVoice.addListener(_checkQuickVoice);
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(quickVoice.listen());
    var leaves = false;
    var opensChat = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => QuickVoiceSheet(
        controller: quickVoice,
        onDone: () {
          leaves = true;
          Navigator.of(context).pop();
        },
        onOpenChat: () {
          opensChat = true;
          Navigator.of(context).pop();
        },
      ),
    );
    _quickVoice = null;
    final openChat = quickVoice.host?.openChat;
    quickVoice.dispose();
    if (opensChat) {
      openChat?.call();
    } else if (leaves) {
      unawaited(_quickVoiceDevice.leaveApp());
    }
  }

  /// Ends a spoken request that nothing can answer.
  void _checkQuickVoice() {
    final problem = _controller.bootstrapError;
    if (_controller.phase == AuthPhase.checking && problem != null) {
      _quickVoice?.failToStart(problem);
    }
    if (_controller.phase == AuthPhase.unauthenticated && _quickVoice != null) {
      _navigator.currentState?.popUntil((route) => route.isFirst);
    }
  }

  void _setQuickVoiceHost(QuickVoiceHost? host) {
    _quickVoiceHost = host;
    // The shell calls this while it builds.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _quickVoice?.setHost(_quickVoiceHost);
    });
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
      _controller.removeListener(_checkQuickVoice);
      if (_ownsController) {
        _controller.dispose();
        _ownedApiClient?.close();
      }
      _initController();
      _controller.addListener(_checkQuickVoice);
      if (_controller.phase == AuthPhase.checking) {
        _controller.bootstrap();
      }
    }
  }

  void _showLanguage() {
    setState(() {});
    rebuildTexts(context);
  }

  @override
  void dispose() {
    appLanguage.removeListener(_showLanguage);
    _lifecycle.dispose();
    _quickVoiceDevice.stopListening();
    _controller.removeListener(_checkQuickVoice);
    _quickVoice?.dispose();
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
          navigatorKey: _navigator,
          navigatorObservers: [_keyboard],
          debugShowCheckedModeBanner: false,
          theme: JarvisTheme.light(_controller.accent),
          darkTheme: JarvisTheme.dark(_controller.accent),
          themeMode: effectiveThemeMode,
          locale: Locale(appLanguage.value.name),
          supportedLocales: [
            for (final language in AppLanguage.values) Locale(language.name),
          ],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: switch (_controller.phase) {
            AuthPhase.checking => _BootstrapLoadingView(
              controller: _controller,
            ),
            AuthPhase.unauthenticated => AuthGateScreen(
              controller: _controller,
            ),
            AuthPhase.authenticated => JarvisShell(
              authController: _controller,
              voiceService: _voice,
              onQuickVoiceHost: _setQuickVoiceHost,
              onSpeak: _startQuickVoice,
            ),
          },
        );
      },
    );
  }
}

class _BootstrapLoadingView extends StatelessWidget {
  const _BootstrapLoadingView({required this.controller});

  final AuthController controller;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final bootstrapError = controller.bootstrapError;
    final onDevice = controller.isOnDevice;
    final details = controller.bootstrapErrorDetails ?? '';

    return Scaffold(
      backgroundColor: tokens.bgCanvas,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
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
                  if (bootstrapError == null) ...[
                    SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: tokens.brandAccent,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      onDevice
                          ? tr('Starting JARVIS...', 'Menyiapkan JARVIS...')
                          : tr('Connecting to JARVIS...', 'Menghubungi JARVIS...'),
                      style: textTheme.titleSmall,
                      textAlign: TextAlign.center,
                    ),
                    if (!onDevice) ...[
                      const SizedBox(height: 6),
                      Text(
                        tr(
                          'Free-tier servers may take 30–60s to wake up.',
                          'Server gratis bisa perlu 30–60 detik untuk bangun.',
                        ),
                        key: const Key('bootstrap_waking_hint'),
                        style: textTheme.bodySmall?.copyWith(
                          color: tokens.textSecondary,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ] else ...[
                    Container(
                      padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
                      decoration: BoxDecoration(
                        color: tokens.bgSurface,
                        borderRadius: BorderRadius.circular(JarvisRadii.card),
                        border: Border.all(color: tokens.semanticDangerBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Icon(
                                onDevice
                                    ? Icons.error_outline
                                    : Icons.cloud_off_outlined,
                                size: 20,
                                color: tokens.semanticDanger,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  onDevice
                                      ? tr('JARVIS did not start', 'JARVIS gagal dimulai')
                                      : tr('Unable to reach server', 'Server tidak bisa dihubungi'),
                                  style: textTheme.titleSmall,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            bootstrapError,
                            style: textTheme.bodySmall?.copyWith(
                              color: tokens.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 16),
                          FilledButton(
                            key: const Key('bootstrap_retry_button'),
                            onPressed: onDevice
                                ? controller.restartApp
                                : controller.bootstrap,
                            child: Text(onDevice ? tr('Restart', 'Mulai ulang') : tr('Retry', 'Coba lagi')),
                          ),
                          const SizedBox(height: 8),
                          if (onDevice)
                            OutlinedButton(
                              key: const Key('bootstrap_copy_details_button'),
                              onPressed: () async {
                                final messenger = ScaffoldMessenger.of(context);
                                await Clipboard.setData(
                                  ClipboardData(
                                    text: '$bootstrapError\n$details',
                                  ),
                                );
                                messenger.showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      tr('Details copied', 'Rincian disalin'),
                                    ),
                                  ),
                                );
                              },
                              child: Text(tr('Copy details', 'Salin rincian')),
                            )
                          else
                            OutlinedButton(
                              key: const Key('bootstrap_sign_out_button'),
                              onPressed: controller.isSigningOut
                                  ? null
                                  : controller.logout,
                              child: Text(
                                controller.isSigningOut
                                    ? tr('Signing out...', 'Sedang keluar...')
                                    : tr('Sign Out', 'Keluar'),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
