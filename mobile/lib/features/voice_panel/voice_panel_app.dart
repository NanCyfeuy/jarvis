import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../../core/assistant_name.dart';
import '../../core/device/voice_panel_device.dart';
import '../../core/l10n.dart';
import '../../core/motion.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/storage/token_storage.dart';
import '../../core/theme.dart';
import '../../core/voice/voice_service.dart';
import '../../shared/widgets/display_scale.dart';
import '../app_lock/app_lock.dart';
import '../app_lock/lock_gate.dart';
import '../app_lock/lock_screen.dart';
import '../auth/auth_controller.dart';
import '../chat/chat_controller.dart';
import '../quick_voice/quick_voice_controller.dart';
import '../quick_voice/quick_voice_sheet.dart';
import 'phone_upkeep.dart';

/// How long a finished reply of [length] characters stays: the time to read it
/// slowly, or only a moment when it was read aloud.
Duration closingDelay(int length, {required bool wasSpoken}) => wasSpoken
    ? const Duration(seconds: 4)
    : Duration(milliseconds: (4000 + 60 * length).clamp(6000, 30000));

/// One spoken request over the app in front, without opening JARVIS. It runs in
/// an engine of its own next to that of the app, or while the app is closed,
/// and shares the server, the session and the storage with it.
class VoicePanelApp extends StatefulWidget {
  const VoicePanelApp({
    super.key,
    this.appLock,
    this.authController,
    this.voiceService,
    this.device = const VoicePanelDevice(),
  });

  /// Already loaded. Used unless there is an [authController], which has its own.
  final AppLock? appLock;
  final AuthController? authController;
  final VoiceInteractionService? voiceService;
  final VoicePanelDevice device;

  @override
  State<VoicePanelApp> createState() => _VoicePanelAppState();
}

class _VoicePanelAppState extends State<VoicePanelApp>
    with SingleTickerProviderStateMixin {
  late final AuthController _auth;
  late final VoiceInteractionService _voice =
      widget.voiceService ?? DeviceVoiceInteractionService();
  late final AnimationController _slide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );
  late final AppLifecycleListener _lifecycle;
  final _navigator = GlobalKey<NavigatorState>();

  /// Null until the lock is open.
  QuickVoiceController? _request;

  /// These two exist once JARVIS has started.
  ChatController? _chat;
  PhoneUpkeep? _upkeep;
  String? _language;

  Timer? _closing;
  bool _isTouched = false;
  bool _wasSpoken = false;
  bool _wasStreaming = false;

  /// Out of sight, or on the way there.
  bool _isClosed = false;

  AppLock get _lock => _auth.appLock;
  bool get _isShut => LockGate.isShut(_lock, _auth);

  @override
  void initState() {
    super.initState();
    _auth = widget.authController ?? _createAuth();
    _auth.addListener(_onStarted);
    _lock.addListener(_onLockChanged);
    _lifecycle = AppLifecycleListener(
      onHide: () {
        // The lock of the phone can cover the panel with its question.
        if (!_lock.isAsking) {
          _close();
        }
      },
    );
    _readLanguage();
    if (_auth.phase == AuthPhase.checking) {
      unawaited(_auth.bootstrap());
    }
    widget.device.listen(_onPressedAgain);
    _onLockChanged();
    _slide.forward();
  }

  AuthController _createAuth() {
    final storage = SecureTokenStorage();
    late final AuthController auth;
    auth = AuthController(
      apiClient: JarvisApiClient(
        storage: storage,
        onSessionExpired: () => auth.handleSessionExpired(),
      ),
      storage: storage,
      appLock: widget.appLock,
      isPanel: true,
    );
    return auth;
  }

  Future<void> _readLanguage() async {
    try {
      _language = await _auth.apiClient.storage.readLanguage();
    } catch (_) {
      // The default of the chat holds.
    }
  }

  @override
  void dispose() {
    _closing?.cancel();
    widget.device.stopListening();
    _lifecycle.dispose();
    _auth.removeListener(_onStarted);
    _lock.removeListener(_onLockChanged);
    _request?.dispose();
    _chat?.dispose();
    _upkeep?.dispose();
    _slide.dispose();
    if (widget.authController == null) {
      _auth.dispose();
      _auth.apiClient.close();
    }
    super.dispose();
  }

  // Starting.

  void _onLockChanged() {
    if (_isShut || _request != null || _isClosed) {
      return;
    }
    final request = QuickVoiceController(
      voice: _voice,
      readLanguage: _auth.apiClient.storage.readLanguage,
      storage: _auth.apiClient.storage,
    );
    setState(() => _request = request);
    request
      ..setHost(_host)
      ..addListener(_onChanged);
    if (_auth.phase != AuthPhase.unauthenticated) {
      unawaited(request.listen());
    }
    _onStarted();
  }

  QuickVoiceHost? _host;

  void _onStarted() {
    if (_auth.phase == AuthPhase.authenticated && _host == null) {
      _createHost();
    }
    final request = _request;
    if (request == null) {
      // Without a sign-in there is nothing to lock.
      _onLockChanged();
      return;
    }
    switch (_auth.phase) {
      case AuthPhase.authenticated:
        request.setHost(_host);
      case AuthPhase.checking:
        if (_auth.bootstrapError case final problem?) {
          request.failToStart(problem);
        }
      case AuthPhase.unauthenticated:
        request.refuse(
          tr(
            'Open JARVIS to sign in. The voice button works here after that.',
            'Buka JARVIS untuk masuk. Setelah itu tombol suara bisa '
                'dipakai di sini.',
          ),
        );
    }
  }

  void _createHost() {
    final upkeep = _upkeep = PhoneUpkeep(_auth);
    final chat = _chat = ChatController(
      apiClient: _auth.apiClient,
      voiceService: _voice,
      preferredLanguageGetter: () => _language ?? 'id',
      onWorkspaceMutated: _onDataChanged,
    )..addListener(_onChatChanged);
    _host = QuickVoiceHost(
      chat: chat,
      saveTask: (text) async {
        final problem = await upkeep.tasks.createSpokenTask(text);
        if (problem == null) {
          _onDataChanged();
        }
        return problem;
      },
      openChat: _openApp,
    );
    unawaited(chat.loadConversations());
  }

  void _onDataChanged() {
    _upkeep?.start();
    unawaited(widget.device.noteChange());
  }

  void _onChatChanged() {
    final isStreaming = _chat!.isStreaming;
    if (_wasStreaming && !isStreaming) {
      // The same conversation may be open in the app.
      unawaited(widget.device.noteChange());
    }
    _wasStreaming = isStreaming;
  }

  void _onChanged() {
    _onStartFailed();
    if (_request?.phase == QuickVoicePhase.listening) {
      _wasSpoken = false;
    } else if (_chat?.speakingMessageId != null) {
      _wasSpoken = true;
    }
    _planClosing();
  }

  /// The words can be known after JARVIS has failed to start.
  void _onStartFailed() {
    final problem = _auth.bootstrapError;
    if (_auth.phase == AuthPhase.checking && problem != null) {
      _request?.failToStart(problem);
    }
  }

  Future<void> _listenAgain() async {
    if (_auth.phase == AuthPhase.checking && _auth.bootstrapError != null) {
      unawaited(_auth.bootstrap());
    }
    await _request?.listen();
  }

  Future<void> _onPressedAgain() async {
    if (!_isClosed) {
      await _listenAgain();
      return;
    }
    _isClosed = false;
    _chat?.isOutOfSight = false;
    if (_lock.isOn) {
      // As if it had started anew.
      await _lock.load();
    }
    if (!mounted) {
      return;
    }
    unawaited(_slide.forward());
    _onLockChanged();
    if (_auth.phase == AuthPhase.checking && _auth.bootstrapError != null) {
      unawaited(_auth.bootstrap());
    }
  }

  // Closing.

  /// Whether a reply is there that waits for nothing.
  bool get _isFinished {
    final request = _request;
    final chat = _chat;
    if (request == null || _isTouched || _isClosed) {
      return false;
    }
    if (request.phase == QuickVoicePhase.savedAsTask) {
      return true;
    }
    final reply = request.reply;
    return request.phase == QuickVoicePhase.answered &&
        chat != null &&
        reply != null &&
        chat.errorMessage == null &&
        chat.busyProposalIds.isEmpty &&
        chat.speakingMessageId == null &&
        !chat.isAwaitingAnswer &&
        // A question of the assistant wants an answer.
        !reply.content.trimRight().endsWith('?') &&
        !reply.inlineActions.any(
          (action) => action.isApprovalCard && action.status == 'pending',
        );
  }

  void _planClosing() {
    _closing?.cancel();
    if (!_isFinished) {
      return;
    }
    final reply = _request!.reply;
    final length =
        (reply?.content.length ?? 0) + 60 * (reply?.inlineActions.length ?? 0);
    _closing = Timer(closingDelay(length, wasSpoken: _wasSpoken), () {
      final context = _navigator.currentContext;
      if (context == null || !context.mounted) {
        return;
      }
      // Who uses a screen reader closes it alone, and so does who edits.
      if (MediaQuery.accessibleNavigationOf(context) ||
          (_navigator.currentState?.canPop() ?? false)) {
        _planClosing();
      } else {
        _close();
      }
    });
  }

  void _setTouched(bool isTouched) {
    _isTouched = isTouched;
    _planClosing();
  }

  /// Shows the app behind it at once. A reply that is on its way and the alarms
  /// that follow from it are finished first, and then the panel ends.
  Future<void> _close() async {
    if (_isClosed) {
      return;
    }
    _isClosed = true;
    _isTouched = false;
    _closing?.cancel();
    _navigator.currentState?.popUntil((route) => route.isFirst);
    final chat = _chat;
    chat?.isOutOfSight = true;
    final request = _request;
    _request = null;
    // Stops the microphone.
    request?.dispose();
    unawaited(chat?.stopVoiceInteraction());
    await _slide.reverse();
    if (!_isClosed) {
      return;
    }
    await widget.device.hide();
    await _finishWork();
    if (_isClosed) {
      await widget.device.finish();
    }
  }

  Future<void> _finishWork() async {
    final chat = _chat;
    if (chat == null) {
      return;
    }
    bool isBusy() => chat.isStreaming || chat.busyProposalIds.isNotEmpty;
    if (isBusy()) {
      final isIdle = Completer<void>();
      void check() {
        if (!isBusy() && !isIdle.isCompleted) {
          isIdle.complete();
        }
      }

      chat.addListener(check);
      await isIdle.future;
      if (mounted) {
        chat.removeListener(check);
      }
    }
    await _upkeep?.isDone;
  }

  /// The app asks for its own lock, so this is no way around it.
  Future<void> _openApp() async {
    await widget.device.openApp(
      _isShut || (_chat?.messages.isEmpty ?? true)
          ? null
          : _chat?.activeConversation?.id,
    );
    await _close();
  }

  Future<void> _openSettings() async {
    await widget.device.openSettings();
    await _close();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_auth, _lock]),
    builder: (context, _) => MaterialApp(
      title: assistantName,
      navigatorKey: _navigator,
      debugShowCheckedModeBanner: false,
      color: Colors.transparent,
      theme: JarvisTheme.light(_auth.accent),
      darkTheme: JarvisTheme.dark(_auth.accent),
      themeMode: _auth.themeMode,
      builder: (context, child) =>
          DisplayScale(scale: _auth.displaySize.scale, child: child!),
      locale: Locale(appLanguage.value.name),
      supportedLocales: [
        for (final language in AppLanguage.values) Locale(language.name),
      ],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: _PanelFrame(
        slide: _slide,
        onClose: _close,
        onTouch: _setTouched,
        child: _content(),
      ),
    ),
  );

  Widget _content() {
    final request = _request;
    if (_isShut) {
      return LockScreen(
        lock: _lock,
        authController: _auth,
        onOpenApp: _openApp,
      );
    }
    if (request == null) {
      return const SizedBox(height: 120);
    }
    return QuickVoiceSheet(
      controller: request,
      isPanel: true,
      onDone: _close,
      onOpenChat: _openApp,
      onOpenSettings: _openSettings,
      onAgain: _listenAgain,
    );
  }
}

/// The panel at the bottom of an otherwise empty window.
class _PanelFrame extends StatelessWidget {
  const _PanelFrame({
    required this.slide,
    required this.onClose,
    required this.onTouch,
    required this.child,
  });

  final Animation<double> slide;
  final VoidCallback onClose;
  final ValueChanged<bool> onTouch;
  final Widget child;

  /// As wide as a phone, also on a tablet and in landscape.
  static const _maxWidth = 560.0;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final theme = Theme.of(context).bottomSheetTheme;
    final position = motionOf(context) != MotionLevel.full
        ? const AlwaysStoppedAnimation(Offset.zero)
        : slide
              .drive(CurveTween(curve: Curves.easeOutCubic))
              .drive(Tween(begin: const Offset(0, 1), end: Offset.zero));
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          onClose();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            Positioned.fill(
              child: FadeTransition(
                opacity: slide,
                child: ModalBarrier(
                  key: const Key('voice_panel_outside'),
                  color: const Color(0x52000000),
                  onDismiss: onClose,
                  semanticsLabel: tr('Close', 'Tutup'),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: EdgeInsets.only(
                  top: media.padding.top + 16,
                  bottom: media.viewInsets.bottom,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: _maxWidth),
                  child: SlideTransition(
                    position: position,
                    child: Listener(
                      onPointerDown: (_) => onTouch(true),
                      onPointerUp: (_) => onTouch(false),
                      onPointerCancel: (_) => onTouch(false),
                      child: Semantics(
                        scopesRoute: true,
                        namesRoute: true,
                        explicitChildNodes: true,
                        label: assistantName,
                        child: Material(
                          key: const Key('voice_panel'),
                          color: theme.backgroundColor,
                          shape: theme.shape,
                          clipBehavior: Clip.antiAlias,
                          child: SafeArea(
                            top: false,
                            child: SizedBox(
                              width: double.infinity,
                              child: child,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
