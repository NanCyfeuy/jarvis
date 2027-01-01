import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/assistant_name.dart';
import '../../core/device/phone_calendar.dart';
import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/option_sheet.dart';
import 'google_client_sheet.dart';
import 'profile_controller.dart';
import 'profile_sheet.dart';
import 'settings_page.dart';

/// The apps JARVIS may read and write: calendar, mail, files and notes.
class ConnectionsPage extends StatefulWidget {
  const ConnectionsPage({
    super.key,
    required this.controller,
    this.onOpenExternalUrl,
  });

  final ProfileController controller;
  final Future<bool> Function(Uri uri)? onOpenExternalUrl;

  @override
  State<ConnectionsPage> createState() => _ConnectionsPageState();
}

class _ConnectionsPageState extends State<ConnectionsPage>
    with WidgetsBindingObserver {
  /// Whether the user left the app to sign in at the provider.
  bool _awaitsSignIn = false;

  ProfileController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _awaitsSignIn) {
      _awaitsSignIn = false;
      _controller.refreshIntegrations(notifyWorkspaceOnChange: true);
    }
  }

  void _tell(String text) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  /// Asks for the permission and for the calendar, and connects it.
  Future<void> _usePhone(IntegrationCatalogItem item) async {
    final phone = _controller.phone!;
    final List<PhoneAccount> accounts;
    try {
      if (!await phone.askPermission()) {
        if (mounted) {
          await _explainPermission(phone);
        }
        return;
      }
      accounts = await phone.calendars();
    } catch (_) {
      _tell(
        tr(
          'The calendars of this phone could not be read.',
          'Kalender ponsel ini tidak bisa dibaca.',
        ),
      );
      return;
    }
    if (!mounted) {
      return;
    }
    if (accounts.isEmpty) {
      _tell(
        tr(
          'This phone has no calendar that can be written to. Add a Google '
              'account to the phone and show its calendar.',
          'Ponsel ini belum punya kalender yang bisa diisi. Tambahkan akun '
              'Google ke ponsel dan tampilkan kalendernya.',
        ),
      );
      return;
    }
    // The calendar that also reaches Google comes first.
    int rank(PhoneAccount account) =>
        (account.isGoogle ? 0 : 2) + (account.isPrimary ? 0 : 1);
    accounts.sort((a, b) => rank(a).compareTo(rank(b)));
    final account = accounts.length == 1
        ? accounts.single
        : await pickOption(context, {
            for (final account in accounts)
              account: account.name == account.accountName
                  ? account.name
                  : '${account.name} (${account.accountName})',
          }, accounts.first);
    if (account == null || !mounted) {
      return;
    }
    final before = item.connection;
    final isConnected = await _controller.connectPhoneCalendar(account);
    if (!isConnected) {
      _tell(
        _controller.errorMessage ?? tr('Could not connect.', 'Belum bisa terhubung.'),
      );
      return;
    }
    if (!await phone.syncNow(account.id)) {
      await phone.askAccount();
      await phone.syncNow(account.id);
    }
    if (before != null &&
        (before.authType == 'oauth2' || before.authType == 'device')) {
      _tell(
        tr(
          'Connected. Copies in the former calendar stay there.',
          'Terhubung. Salinan di kalender sebelumnya tetap ada di sana.',
        ),
      );
    }
  }

  Future<void> _explainPermission(PhoneCalendar phone) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tr('Calendar not allowed', 'Kalender belum diizinkan')),
      content: Text(
        tr(
          '$assistantName needs the calendar permission to write activities to '
              'the calendar of this phone and to show its events. Allow it in '
              'the settings of the app, under Permissions.',
          '$assistantName perlu izin kalender untuk menulis kegiatan ke '
              'kalender ponsel ini dan menampilkan acaranya. Izinkan di '
              'pengaturan aplikasi, bagian Izin.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Not now', 'Nanti')),
        ),
        TextButton(
          key: const Key('phone_calendar_settings'),
          onPressed: () {
            Navigator.of(context).pop();
            phone.openSettings().ignore();
          },
          child: Text(tr('Open settings', 'Buka pengaturan')),
        ),
      ],
    ),
  );

  Future<void> _signIn(String provider) async {
    final info = await _controller.startOAuthAuthorize(provider);
    final uri = Uri.tryParse(info?.authorizationUrl ?? '');
    if (info == null || uri == null || !mounted) {
      return;
    }
    _awaitsSignIn = true;
    var isOpen = false;
    try {
      isOpen =
          await (widget.onOpenExternalUrl?.call(uri) ??
              launchUrl(uri, mode: LaunchMode.externalApplication));
    } catch (_) {
      isOpen = false;
    }
    if (isOpen || !mounted) {
      return;
    }
    try {
      await Clipboard.setData(ClipboardData(text: '$uri'));
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'Could not open browser. Link copied to clipboard.',
              'Peramban tidak bisa dibuka. Tautan disalin.',
            ),
          ),
        ),
      );
    }
  }

  void _connectDirectly(IntegrationCatalogItem item, String authType) =>
      showProfileSheet(
        context,
        (_) => _DirectSheet(
          controller: _controller,
          item: item,
          authType: authType,
        ),
      );

  @override
  Widget build(BuildContext context) => SettingsPage(
    title: tr('Connected apps', 'Aplikasi terhubung'),
    controller: _controller,
    actions: [
      ListenableBuilder(
        listenable: _controller,
        builder: (_, _) => IconButton(
          key: const Key('connected_accounts_refresh_btn'),
          tooltip: tr('Reload', 'Muat ulang'),
          onPressed: _controller.isRefreshingIntegrations
              ? null
              : () => _controller.refreshIntegrations(
                  notifyWorkspaceOnChange: true,
                ),
          icon: const Icon(LucideIcons.refreshCw, size: 20),
        ),
      ),
    ],
    builder: (context) {
      final items = [..._controller.integrations];
      // The calendar is the one that the rest of the app shows.
      final calendar = items.indexWhere(
        (item) => item.provider == 'google_calendar',
      );
      if (calendar > 0) {
        items.insert(0, items.removeAt(calendar));
      }
      return [
        if (items.isEmpty)
          EmptyText(
            tr(
              'No apps can be connected yet.',
              'Belum ada aplikasi yang bisa dihubungkan.',
            ),
          ),
        for (final item in items) _card(context, item),
      ];
    },
  );

  Widget _card(BuildContext context, IntegrationCatalogItem item) {
    final tokens = context.jarvis;
    final connection = item.connection;
    final isConnected = connection?.isConnected ?? false;
    final needsSignIn = connection?.needsReauth ?? false;
    final isBusy = _controller.busyIntegrationProviders.contains(item.provider);
    final (icon, hue) = _look(item.provider);
    final detail = Theme.of(context).textTheme.bodySmall;
    final account = connection?.accountLabel?.trim() ?? '';
    final error = connection?.lastError?.trim() ?? '';
    VoidCallback? unlessBusy(VoidCallback action) => isBusy ? null : action;

    final buttons = <Widget>[
      if (item.provider == 'google_calendar' &&
          (_controller.phone?.isSupported ?? false))
        FilledButton(
          key: const Key('integration_phone_calendar_btn'),
          onPressed: unlessBusy(() => _usePhone(item)),
          child: Text(
            connection?.authType == 'device'
                ? tr('Change calendar', 'Ganti kalender')
                : tr('Calendar of this phone', 'Kalender ponsel ini'),
          ),
        ),
      if (!isConnected && item.oauthConfigured)
        FilledButton(
          key: Key('integration_oauth_btn_${item.provider}'),
          onPressed: unlessBusy(() => _signIn(item.provider)),
          child: Text(
            needsSignIn
                ? tr('Reconnect', 'Hubungkan lagi')
                : tr('Connect', 'Hubungkan'),
          ),
        ),
      if (!isConnected && item.oauthClientEditable)
        OutlinedButton(
          key: Key('integration_google_client_btn_${item.provider}'),
          onPressed: unlessBusy(
            () => showProfileSheet(
              context,
              (_) => GoogleClientSheet(controller: _controller),
            ),
          ),
          child: Text(
            item.oauthConfigured
                ? tr('Change Google client', 'Ganti Google client')
                : tr('Set up Google', 'Siapkan Google'),
          ),
        ),
      if (!isConnected &&
          item.provider == 'google_calendar' &&
          item.supportsAuthType('ics_url'))
        OutlinedButton(
          key: const Key('integration_direct_btn_google_calendar'),
          onPressed: unlessBusy(() => _connectDirectly(item, 'ics_url')),
          child: Text(tr('Use a calendar link', 'Pakai tautan kalender')),
        ),
      if (!isConnected &&
          item.provider == 'notion' &&
          item.supportsAuthType('api_token'))
        OutlinedButton(
          key: const Key('integration_direct_btn_notion'),
          onPressed: unlessBusy(() => _connectDirectly(item, 'api_token')),
          child: Text(tr('Use a Notion token', 'Pakai token Notion')),
        ),
      if (isConnected || needsSignIn)
        OutlinedButton(
          key: Key('integration_disconnect_btn_${item.provider}'),
          onPressed: unlessBusy(
            () => _controller.disconnectIntegration(item.provider),
          ),
          style: OutlinedButton.styleFrom(foregroundColor: tokens.semanticDanger),
          child: Text(tr('Disconnect', 'Putuskan')),
        ),
    ];

    return AppCard(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppRow(
              leading: IconBubble(icon, hue),
              title: item.displayName,
              subtitleWidget: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_about(item), style: detail),
                  if (account.isNotEmpty) Text(account, style: detail),
                  if (needsSignIn && error.isNotEmpty)
                    Text(
                      error,
                      style: detail?.copyWith(color: tokens.semanticDanger),
                    ),
                ],
              ),
              trailing: isConnected
                  ? HueTag(tr('Connected', 'Terhubung'), JarvisHue.green)
                  : needsSignIn
                  ? HueTag(tr('Sign in again', 'Masuk lagi'), JarvisHue.orange)
                  : null,
            ),
            if (isConnected && connection?.authType == 'device')
              if (_controller.phone case final phone?) PhoneSyncNotice(phone: phone),
            if (buttons.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: Wrap(spacing: 8, runSpacing: 4, children: buttons),
              ),
          ],
        ),
      ],
    );
  }

  static (IconData, JarvisHue) _look(String provider) => switch (provider) {
    'google_calendar' => (LucideIcons.calendarDays, JarvisHue.blue),
    'gmail' => (LucideIcons.mail, JarvisHue.red),
    'google_drive' => (LucideIcons.folder, JarvisHue.green),
    'notion' => (LucideIcons.fileText, JarvisHue.violet),
    _ => (LucideIcons.plug, JarvisHue.blue),
  };

  static String _about(IntegrationCatalogItem item) => switch (item.provider) {
    'google_calendar' => switch (item.connection?.authType) {
      'ics_url' => tr(
        'Read only. Activities of $assistantName do not go there',
        'Hanya dibaca. Kegiatan $assistantName tidak masuk ke sana',
      ),
      'device' => tr(
        'Calendar of a phone, synced by that phone',
        'Kalender ponsel, disinkronkan oleh ponsel itu',
      ),
      _ => tr('Read and plan events', 'Melihat dan membuat acara'),
    },
    'gmail' => tr(
      'Read mail, send after your approval',
      'Membaca email, mengirim setelah Anda izinkan',
    ),
    'google_drive' => tr('Find and read files', 'Mencari dan membaca berkas'),
    'notion' => tr('Find and read pages', 'Mencari dan membaca halaman'),
    _ => item.description,
  };
}

class _DirectSheet extends StatefulWidget {
  const _DirectSheet({
    required this.controller,
    required this.item,
    required this.authType,
  });

  final ProfileController controller;
  final IntegrationCatalogItem item;
  final String authType;

  @override
  State<_DirectSheet> createState() => _DirectSheetState();
}

class _DirectSheetState extends State<_DirectSheet> {
  final _credential = TextEditingController();
  final _label = TextEditingController();
  String? _error;
  bool _isSaving = false;

  bool get _isLink => widget.authType == 'ics_url';

  @override
  void dispose() {
    _credential.dispose();
    _label.dispose();
    super.dispose();
  }

  String? _problem(String credential) {
    if (credential.isEmpty) {
      return _isLink
          ? tr('Enter the calendar link.', 'Isi tautan kalender.')
          : tr('Enter the token.', 'Isi token.');
    }
    final uri = Uri.tryParse(credential);
    final isWeb =
        uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
    return !_isLink || isWeb
        ? null
        : tr(
            'The link must start with http:// or https://',
            'Tautan harus diawali http:// atau https://',
          );
  }

  Future<void> _save() async {
    if (_isSaving) {
      return;
    }
    final credential = _credential.text.trim();
    final label = _label.text.trim();
    final problem = _problem(credential);
    setState(() {
      _error = problem;
      _isSaving = problem == null;
    });
    if (problem != null) {
      return;
    }
    final isDone = await widget.controller.connectDirectIntegration(
      provider: widget.item.provider,
      authType: widget.authType,
      credential: credential,
      accountLabel: label.isEmpty ? null : label,
    );
    if (!mounted) {
      return;
    }
    if (isDone) {
      closeProfileSheet(context);
      return;
    }
    setState(() {
      _isSaving = false;
      _error =
          widget.controller.errorMessage ??
          tr('Could not connect.', 'Belum bisa terhubung.');
    });
  }

  @override
  Widget build(BuildContext context) => ProfileFormSheet(
    title: _isLink
        ? tr('Calendar link', 'Tautan kalender')
        : tr(
            'Connect ${widget.item.displayName}',
            'Hubungkan ${widget.item.displayName}',
          ),
    fields: [
      Text(
        _isLink
            ? tr(
                'Paste the secret iCal address (.ics) of your calendar. $assistantName '
                    'can then read it, but not change it.',
                'Tempel alamat iCal rahasia (.ics) kalender Anda. $assistantName bisa '
                    'membacanya, tetapi tidak mengubahnya.',
              )
            : tr(
                'Paste the token of your integration.',
                'Tempel token integrasi Anda.',
              ),
        style: Theme.of(context).textTheme.bodySmall,
      ),
      TextField(
        key: const Key('integration_direct_credential_input'),
        controller: _credential,
        enabled: !_isSaving,
        obscureText: !_isLink,
        autocorrect: false,
        keyboardType: _isLink
            ? TextInputType.url
            : TextInputType.visiblePassword,
        decoration: InputDecoration(
          labelText: _isLink ? tr('Link', 'Tautan') : 'Token',
          hintText: _isLink ? 'https://…/basic.ics' : null,
        ),
      ),
      TextField(
        key: const Key('integration_direct_label_input'),
        controller: _label,
        enabled: !_isSaving,
        decoration: InputDecoration(
          labelText: tr('Name (optional)', 'Nama (boleh kosong)'),
        ),
      ),
    ],
    error: _error,
    errorKey: const Key('integration_direct_error'),
    saveKey: const Key('integration_direct_submit_btn'),
    saveLabel: tr('Connect', 'Hubungkan'),
    saving: _isSaving,
    onSave: _save,
  );
}

/// Says so when changes reach Google and come from there late or never, and
/// leads to what helps.
class PhoneSyncNotice extends StatefulWidget {
  const PhoneSyncNotice({super.key, required this.phone});

  final PhoneCalendar phone;

  @override
  State<PhoneSyncNotice> createState() => _PhoneSyncNoticeState();
}

class _PhoneSyncNoticeState extends State<PhoneSyncNotice>
    with WidgetsBindingObserver {
  bool _isSyncing = true;
  bool _canSync = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _look();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _look();
    }
  }

  Future<void> _look() async {
    final isSyncing = await widget.phone.syncsAccounts();
    final canSync = await widget.phone.canSync();
    if (mounted && (isSyncing != _isSyncing || canSync != _canSync)) {
      setState(() {
        _isSyncing = isSyncing;
        _canSync = canSync;
      });
    }
  }

  Future<void> _allow() async {
    await widget.phone.askAccount();
    await _look();
  }

  @override
  Widget build(BuildContext context) => _isSyncing && _canSync
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                !_canSync
                    ? tr(
                        'Changes made in Google can arrive here late. Allow '
                            'your account, so that $assistantName can ask the '
                            'phone to sync this calendar.',
                        'Perubahan dari Google bisa terlambat masuk. Izinkan '
                            'akun Anda, supaya $assistantName bisa meminta '
                            'ponsel menyinkronkan kalender ini.',
                      )
                    : tr(
                  'This phone does not sync its accounts on its own, so '
                      'activities do not reach Google and new events do not '
                      'come from there. Turn on automatic sync in the settings '
                      'of the phone, under Accounts.',
                  'Ponsel ini tidak menyinkronkan akunnya sendiri, jadi '
                      'kegiatan belum sampai ke Google dan acara baru tidak '
                      'masuk. Nyalakan sinkronisasi otomatis di pengaturan '
                      'ponsel, bagian Akun.',
                ),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: context.jarvis.semanticDanger,
                ),
              ),
              if (!_canSync)
                TextButton(
                  key: const Key('phone_sync_account'),
                  onPressed: _allow,
                  child: Text(tr('Allow the account', 'Izinkan akun')),
                )
              else
              TextButton(
                key: const Key('phone_sync_settings'),
                onPressed: () => widget.phone.openSyncSettings().ignore(),
                child: Text(tr('Open settings', 'Buka pengaturan')),
              ),
            ],
          ),
        );
}
