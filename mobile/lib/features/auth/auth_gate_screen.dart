import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/network/api_models.dart';
import '../../core/network/server_address.dart';
import '../../core/notifications/reminder_notification_service.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../backup/backup_sheets.dart';
import 'auth_controller.dart';

class AuthGateScreen extends StatefulWidget {
  const AuthGateScreen({super.key, required this.controller});

  final AuthController controller;

  @override
  State<AuthGateScreen> createState() => _AuthGateScreenState();
}

class _AuthGateScreenState extends State<AuthGateScreen> {
  late final TextEditingController _serverUrlController;
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _identifierController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _assistantController = TextEditingController();
  bool _obscurePassword = true;
  bool _showServerEditor = false;

  @override
  void initState() {
    super.initState();
    // Reads the notification that started the app now, to forget it later.
    widget.controller.notificationScheduler.initialize().ignore();
    final initialUrl = widget.controller.serverUrl;
    _serverUrlController = TextEditingController(
      text: (initialUrl != null && initialUrl.trim().isNotEmpty)
          ? initialUrl
          : (widget.controller.hasPresetServerUrl
                ? widget.controller.defaultServerUrl
                : ''),
    );
    widget.controller.addListener(_syncServerUrlIfEmpty);
    if (widget.controller.hasPresetServerUrl &&
        widget.controller.authStatus == null &&
        !widget.controller.isCheckingServer) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            widget.controller.authStatus == null &&
            !widget.controller.isCheckingServer) {
          widget.controller.checkServer(_serverUrlController.text);
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant AuthGateScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncServerUrlIfEmpty);
      widget.controller.addListener(_syncServerUrlIfEmpty);
      _syncServerUrlIfEmpty();
    }
  }

  void _syncServerUrlIfEmpty() {
    final storedUrl = widget.controller.serverUrl;
    if (_serverUrlController.text.isEmpty &&
        storedUrl != null &&
        storedUrl.isNotEmpty) {
      _serverUrlController.text = storedUrl;
    }
  }

  @override
  void dispose() {
    forgetOpenedNotifications();
    widget.controller.removeListener(_syncServerUrlIfEmpty);
    _serverUrlController.dispose();
    _usernameController.dispose();
    _emailController.dispose();
    _identifierController.dispose();
    _passwordController.dispose();
    _nameController.dispose();
    _assistantController.dispose();
    super.dispose();
  }

  String _formatDbLabel(String rawDb) {
    final lower = rawDb.trim().toLowerCase();
    if (lower == 'sqlite') {
      return 'SQLite';
    }
    if (lower == 'postgresql' || lower == 'postgres') {
      return 'PostgreSQL';
    }
    return rawDb.isEmpty ? 'DB' : rawDb;
  }

  Future<void> _handleCheckServer() async {
    final ok = await widget.controller.checkServer(_serverUrlController.text);
    if (ok && mounted && _showServerEditor) {
      setState(() => _showServerEditor = false);
    }
  }

  Future<void> _handleSubmit() async {
    switch (widget.controller.formMode) {
      case AuthFormMode.setup:
        await widget.controller.submitSetup(
          username: _usernameController.text,
          email: _emailController.text,
          password: _passwordController.text,
        );
      case AuthFormMode.login:
        await widget.controller.submitLogin(
          identifier: _identifierController.text,
          password: _passwordController.text,
        );
      case AuthFormMode.register:
        await widget.controller.submitRegister(
          username: _usernameController.text,
          email: _emailController.text,
          password: _passwordController.text,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        if (controller.needsServerChoice) {
          return _buildServerChoice(tokens, textTheme, controller);
        }
        final health = controller.healthStatus;
        final authStatus = controller.authStatus;
        final subtitle = controller.hasPresetServerUrl
            ? (controller.formMode == AuthFormMode.setup
                  ? tr('Create your personal JARVIS account.', 'Buat akun JARVIS Anda.')
                  : tr('Sign in to your personal JARVIS assistant.', 'Masuk ke JARVIS Anda.'))
            : (controller.formMode == AuthFormMode.setup
                  ? tr('Connect to your self-hosted backend and create the initial owner account.', 'Hubungkan ke server Anda dan buat akun pemilik pertama.')
                  : tr('Connect to your self-hosted backend and sign in to your workspace.', 'Hubungkan ke server Anda, lalu masuk.'));

        return Scaffold(
          backgroundColor: tokens.bgCanvas,
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(
                horizontal: JarvisSpacing.topBarHorizontal,
                vertical: 16,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(tokens, textTheme, subtitle),
                  const SizedBox(height: 18),
                  if (controller.hasPresetServerUrl &&
                      health != null &&
                      health.isOk &&
                      !_showServerEditor)
                    _buildPresetServerBar(tokens, textTheme, controller, health)
                  else
                    _buildServerCard(tokens, textTheme, controller, health),
                  const SizedBox(height: JarvisSpacing.sectionGap),
                  _buildAuthCard(tokens, textTheme, controller, authStatus),
                  const SizedBox(height: JarvisSpacing.sectionGap),
                  _buildSecurityFooter(tokens, textTheme),
                  if (controller.canRunOnDevice) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      key: const Key('auth_use_phone_instead_button'),
                      onPressed: controller.isSubmitting
                          ? null
                          : controller.chooseServerAgain,
                      child: Text(tr('Keep my data on this phone instead', 'Simpan data di HP ini saja')),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildServerChoice(
    JarvisTokens tokens,
    TextTheme textTheme,
    AuthController controller,
  ) {
    Future<void> start() => controller.useOnDevice(
      username: _nameController.text.trim().isEmpty
          ? null
          : _nameController.text.trim(),
      assistantName: cleanName(_assistantController.text),
    );

    final note = textTheme.bodySmall?.copyWith(color: tokens.textSecondary);
    return Scaffold(
      backgroundColor: tokens.bgCanvas,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 40, 24, 16),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (constraints.maxHeight - 56).clamp(
                  0,
                  double.infinity,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _buildHeader(
                    tokens,
                    textTheme,
                    tr('Your personal assistant for tasks, reminders and money.', 'Asisten pribadi untuk tugas, pengingat, kebiasaan, dan keuangan.'),
                  ),
                  const SizedBox(height: 40),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(tr('Use this phone', 'Pakai HP ini'), style: textTheme.titleLarge),
                      const SizedBox(height: 6),
                      Text(
                        tr('Your data stays on this phone and works offline. Chat and connected accounts need the internet.', 'Data Anda tetap di HP ini dan bisa dipakai tanpa internet. Percakapan dan akun yang terhubung butuh internet.'),
                        style: note,
                      ),
                      const SizedBox(height: 20),
                      _FieldLabel(
                        label: tr('Your name (optional)', 'Nama Anda (boleh kosong)'),
                        tokens: tokens,
                        textTheme: textTheme,
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        key: const Key('on_device_name_field'),
                        controller: _nameController,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.next,
                        autocorrect: false,
                        inputFormatters: [LengthLimitingTextInputFormatter(100)],
                        decoration: const InputDecoration(hintText: 'Alex'),
                      ),
                      const SizedBox(height: 16),
                      _FieldLabel(
                        label: tr('Name of your assistant (optional)', 'Nama asisten Anda (boleh kosong)'),
                        tokens: tokens,
                        textTheme: textTheme,
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        key: const Key('on_device_assistant_field'),
                        controller: _assistantController,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.done,
                        autocorrect: false,
                        inputFormatters: const [NameLengthFormatter()],
                        onSubmitted: (_) => start(),
                        decoration: const InputDecoration(hintText: kAppName),
                      ),
                      const SizedBox(height: 16),
                      MainButton(
                        key: const Key('on_device_start_button'),
                        label: tr('Start', 'Mulai'),
                        onPressed: start,
                      ),
                      const SizedBox(height: 4),
                      TextButton(
                        key: const Key('on_device_restore_button'),
                        onPressed: () => startRestore(context, controller),
                        child: Text(tr('Restore a backup', 'Pulihkan cadangan')),
                      ),
                      const SizedBox(height: 16),
                      Divider(height: 1, color: tokens.borderSubtle),
                      const SizedBox(height: 8),
                      TextButton(
                        key: const Key('choose_remote_server_button'),
                        onPressed: controller.useRemoteServer,
                        style: TextButton.styleFrom(
                          foregroundColor: tokens.textPrimary,
                        ),
                        child: Text(tr('Connect to a server', 'Hubungkan ke server')),
                      ),
                      Text(
                        tr('For a JARVIS server that you run yourself.', 'Untuk server JARVIS yang Anda jalankan sendiri.'),
                        style: note,
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(
    JarvisTokens tokens,
    TextTheme textTheme,
    String subtitle,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        JarvisMark(face: widget.controller.face),
        const SizedBox(height: 20),
        Text('JARVIS', style: textTheme.displaySmall),
        const SizedBox(height: 8),
        Text(
          subtitle,
          style: textTheme.titleLarge?.copyWith(
            color: tokens.textSecondary,
            fontWeight: FontWeight.w400,
            height: 1.4,
          ),
        ),
      ],
    );
  }

  Widget _buildPresetServerBar(
    JarvisTokens tokens,
    TextTheme textTheme,
    AuthController controller,
    HealthStatus health,
  ) {
    final uri = Uri.tryParse(
      controller.serverUrl ?? controller.defaultServerUrl,
    );
    final host = (uri != null && uri.host.isNotEmpty) ? uri.host : null;

    return Container(
      key: const Key('auth_preset_server_bar'),
      padding: const EdgeInsets.symmetric(
        horizontal: JarvisSpacing.cardPadding,
        vertical: 10,
      ),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: tokens.semanticSuccess,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  tr('Connected to JARVIS', 'Terhubung ke JARVIS'),
                  style: textTheme.labelLarge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (host != null)
                  Text(
                    '$host · ${_formatDbLabel(health.db)}',
                    style: textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            key: const Key('auth_change_server_button'),
            onPressed: () => setState(() => _showServerEditor = true),
            child: Text(tr('Change', 'Ganti')),
          ),
        ],
      ),
    );
  }

  Widget _buildServerCard(
    JarvisTokens tokens,
    TextTheme textTheme,
    AuthController controller,
    HealthStatus? health,
  ) {
    return Container(
      padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              Text(tr('Server URL', 'Alamat server'), style: textTheme.titleSmall),
              if (health != null && health.isOk)
                _StatusPill(
                  label: tr('Healthy · ${_formatDbLabel(health.db)}', 'Siap · ${_formatDbLabel(health.db)}'),
                  foreground: tokens.semanticSuccess,
                  background: tokens.semanticSuccessSurface,
                  border: tokens.semanticSuccessBorder,
                )
              else if (controller.connectionError != null)
                _StatusPill(
                  label: tr('Unreachable', 'Tidak terjangkau'),
                  foreground: tokens.semanticDanger,
                  background: tokens.semanticDangerSurface,
                  border: tokens.semanticDangerBorder,
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  key: const Key('auth_server_url_field'),
                  controller: _serverUrlController,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.go,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: (value) =>
                      widget.controller.invalidateServerCheck(draftUrl: value),
                  onSubmitted: (_) => _handleCheckServer(),
                  decoration: const InputDecoration(
                    hintText: 'https://jarvis.home.lan:8000',
                    prefixIcon: Icon(LucideIcons.server, size: 20),
                  ),
                ),
              ),
              const SizedBox(width: JarvisSpacing.buttonGap),
              OutlinedButton(
                key: const Key('auth_check_server_button'),
                onPressed: controller.isCheckingServer
                    ? null
                    : _handleCheckServer,
                child: controller.isCheckingServer
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: tokens.brandAccent,
                        ),
                      )
                    : Text(tr('Check', 'Periksa')),
              ),
            ],
          ),
          if (controller.isCheckingServer) ...[
            const SizedBox(height: 10),
            Text(
              tr('Waking up server — first launch may take 30–60s on free tier.', 'Membangunkan server — pertama kali bisa perlu 30–60 detik.'),
              key: const Key('auth_waking_hint'),
              style: textTheme.bodySmall?.copyWith(color: tokens.textSecondary),
            ),
          ],
          if (controller.connectionError != null) ...[
            const SizedBox(height: 10),
            _InlineErrorBanner(message: controller.connectionError!),
          ],
        ],
      ),
    );
  }

  Widget _buildAuthCard(
    JarvisTokens tokens,
    TextTheme textTheme,
    AuthController controller,
    AuthStatus? authStatus,
  ) {
    return Container(
      padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
      ),
      child: authStatus == null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('Connect Your Server', 'Hubungkan server Anda'), style: textTheme.titleMedium),
                const SizedBox(height: 6),
                Text(
                  tr('Enter your JARVIS server URL above and tap Check to verify connectivity and load sign-in options.', 'Isi alamat server JARVIS di atas, lalu ketuk Periksa untuk melanjutkan.'),
                  style: textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            )
          : _buildAuthFormContent(tokens, textTheme, controller),
    );
  }

  Widget _buildAuthFormContent(
    JarvisTokens tokens,
    TextTheme textTheme,
    AuthController controller,
  ) {
    final mode = controller.formMode;
    final String heading;
    final String? caption;
    final String submitLabel;

    switch (mode) {
      case AuthFormMode.setup:
        heading = tr('First-Run Owner Setup', 'Buat akun pemilik');
        caption =
            tr('Registration locks automatically after owner creation (ALLOW_SIGNUP=false).', 'Pendaftaran terkunci otomatis setelah akun pemilik dibuat (ALLOW_SIGNUP=false).');
        submitLabel = tr('Create Owner & Sign In', 'Buat akun & masuk');
      case AuthFormMode.login:
        heading = tr('Sign In', 'Masuk');
        caption = null;
        submitLabel = tr('Sign In', 'Masuk');
      case AuthFormMode.register:
        heading = tr('Create Account', 'Buat akun');
        caption = tr('Create a user account on this JARVIS server.', 'Buat akun di server JARVIS ini.');
        submitLabel = tr('Create Account & Sign In', 'Buat akun & masuk');
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(heading, style: textTheme.titleMedium),
        if (caption != null) ...[
          const SizedBox(height: 6),
          Text(
            caption,
            style: textTheme.bodySmall?.copyWith(color: tokens.textSecondary),
          ),
        ],
        if (isExposedServer(controller.serverUrl ?? '')) ...[
          const SizedBox(height: 12),
          const _ExposedServerWarning(),
        ],
        const SizedBox(height: 14),
        if (mode == AuthFormMode.setup || mode == AuthFormMode.register) ...[
          _FieldLabel(label: tr('Username', 'Nama pengguna'), tokens: tokens, textTheme: textTheme),
          const SizedBox(height: 6),
          TextField(
            key: const Key('auth_username_field'),
            controller: _usernameController,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            decoration: const InputDecoration(hintText: 'alex'),
          ),
          const SizedBox(height: 12),
          _FieldLabel(label: tr('Email', 'Email'), tokens: tokens, textTheme: textTheme),
          const SizedBox(height: 6),
          TextField(
            key: const Key('auth_email_field'),
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            decoration: const InputDecoration(hintText: 'alex@home.lan'),
          ),
          const SizedBox(height: 12),
        ] else ...[
          _FieldLabel(
            label: tr('Email or Username', 'Email atau nama pengguna'),
            tokens: tokens,
            textTheme: textTheme,
          ),
          const SizedBox(height: 6),
          TextField(
            key: const Key('auth_identifier_field'),
            controller: _identifierController,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            decoration: InputDecoration(
              hintText: tr('alex or alex@home.lan', 'alex atau alex@home.lan'),
            ),
          ),
          const SizedBox(height: 12),
        ],
        _FieldLabel(label: tr('Password', 'Kata sandi'), tokens: tokens, textTheme: textTheme),
        const SizedBox(height: 6),
        TextField(
          key: const Key('auth_password_field'),
          controller: _passwordController,
          obscureText: _obscurePassword,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _handleSubmit(),
          decoration: InputDecoration(
            hintText: tr('Enter password', 'Isi kata sandi'),
            suffixIcon: IconButton(
              onPressed: () {
                setState(() {
                  _obscurePassword = !_obscurePassword;
                });
              },
              tooltip: _obscurePassword ? tr('Show password', 'Tampilkan kata sandi') : tr('Hide password', 'Sembunyikan kata sandi'),
              icon: Icon(
                _obscurePassword
                    ? LucideIcons.eye
                    : LucideIcons.eyeOff,
                size: 20,
              ),
            ),
          ),
        ),
        if (controller.authError != null) ...[
          const SizedBox(height: 12),
          _InlineErrorBanner(message: controller.authError!),
        ],
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('auth_submit_button'),
          onPressed: controller.isSubmitting ? null : _handleSubmit,
          child: controller.isSubmitting
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: tokens.brandOnAccent,
                  ),
                )
              : Text(submitLabel),
        ),
        if (mode == AuthFormMode.login && controller.canRegister) ...[
          const SizedBox(height: 8),
          TextButton(
            key: const Key('auth_toggle_register_button'),
            onPressed: controller.isSubmitting
                ? null
                : () => controller.setFormMode(AuthFormMode.register),
            child: Text(tr('Create an account', 'Buat akun')),
          ),
        ],
        if (mode == AuthFormMode.register) ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: controller.isSubmitting
                ? null
                : () => controller.setFormMode(AuthFormMode.login),
            child: Text(tr('Back to Sign In', 'Kembali ke halaman masuk')),
          ),
        ],
      ],
    );
  }

  Widget _buildSecurityFooter(JarvisTokens tokens, TextTheme textTheme) {
    return Container(
      padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
      decoration: BoxDecoration(
        color: tokens.bgSurfaceRaised,
        borderRadius: BorderRadius.circular(JarvisRadii.banner),
      ),
      child: Row(
        children: [
          Icon(LucideIcons.keyRound, color: tokens.brandAccent, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              tr('JWT tokens stay encrypted on-device in Android Keystore.', 'Kunci masuk tersimpan terenkripsi di HP ini.'),
              style: textTheme.bodySmall?.copyWith(color: tokens.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel({
    required this.label,
    required this.tokens,
    required this.textTheme,
  });

  final String label;
  final JarvisTokens tokens;
  final TextTheme textTheme;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: textTheme.labelMedium?.copyWith(color: tokens.textSecondary),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.label,
    required this.foreground,
    required this.background,
    required this.border,
  });

  final String label;
  final Color foreground;
  final Color background;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(JarvisRadii.pill),
        border: Border.all(color: border),
      ),
      child: Text(
        label,
        style: Theme.of(
          context,
        ).textTheme.labelSmall?.copyWith(color: foreground),
      ),
    );
  }
}

/// Stands above the password, before anything is sent.
class _ExposedServerWarning extends StatelessWidget {
  const _ExposedServerWarning();

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return Container(
      key: const Key('auth_exposed_server_warning'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tokens.semanticWarningSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.button),
        border: Border.all(color: tokens.semanticWarningBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            LucideIcons.triangleAlert,
            size: 18,
            color: tokens.semanticWarning,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              tr(
                'This server has no encryption (http://). Over the internet, '
                    'others can read your password and your data on the way. '
                    'Use an address with https://.',
                'Server ini tanpa enkripsi (http://). Lewat internet, orang '
                    'lain bisa membaca kata sandi dan data Anda di jalan. '
                    'Pakai alamat dengan https://.',
              ),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: tokens.semanticWarning,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InlineErrorBanner extends StatelessWidget {
  const _InlineErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.semanticDangerSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.button),
        border: Border.all(color: tokens.semanticDangerBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(LucideIcons.circleAlert, size: 18, color: tokens.semanticDanger),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: tokens.semanticDanger),
            ),
          ),
        ],
      ),
    );
  }
}
