import 'accent_sheet.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../core/voice/speech_settings.dart';
import '../../shared/widgets/app_ui.dart';
import '../app_lock/app_lock_page.dart';
import '../auth/auth_controller.dart';
import '../backup/backup_page.dart';
import '../notification_sounds/notification_sounds_page.dart';
import '../quick_voice/quick_voice_card.dart';
import '../quick_voice/speech_page.dart';
import 'account_page.dart';
import 'ai_model_page.dart';
import 'ai_slots_page.dart';
import 'audit_log_page.dart';
import 'connections_page.dart';
import 'memory_page.dart';
import 'names_sheet.dart';
import 'permissions_page.dart';
import 'profile_controller.dart';
import 'profile_sheet.dart';
import 'settings_page.dart';
import 'shortcut_sheet.dart';
import 'suggestions_page.dart';
import 'time_zone_page.dart';
import 'today_page_settings.dart';

/// Every setting as one row with its value. A row opens its own page.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.controller,
    required this.authController,
    this.onOpenOverview,
    this.onOpenWeek,
    this.onOpenAchievements,
  });

  final ProfileController controller;
  final AuthController authController;

  /// Opens the summary of the day with the routines.
  final VoidCallback? onOpenOverview;
  final VoidCallback? onOpenWeek;
  final VoidCallback? onOpenAchievements;

  Future<void> _chooseLanguage(BuildContext context) async {
    final language = await showChoiceSheet(
      context,
      title: tr('Language', 'Bahasa'),
      options: {for (final item in AppLanguage.values) item: item.label},
      selected: appLanguage.value,
    );
    if (language != null) {
      authController.setAppLanguage(language);
      // The assistant answers in this language too.
      await controller.updatePreferences({'language': language.name});
    }
  }

  static Map<ThemeMode, String> get _themeNames => {
    ThemeMode.system: tr('Same as the phone', 'Ikuti HP'),
    ThemeMode.light: tr('Light', 'Terang'),
    ThemeMode.dark: tr('Dark', 'Gelap'),
  };

  static Map<JarvisAccent, String> get _accentNames => {
    JarvisAccent.blue: tr('Blue', 'Biru'),
    JarvisAccent.violet: tr('Violet', 'Ungu'),
    JarvisAccent.teal: tr('Teal', 'Toska'),
    JarvisAccent.green: tr('Green', 'Hijau'),
    JarvisAccent.orange: tr('Orange', 'Oranye'),
    JarvisAccent.pink: tr('Pink', 'Merah muda'),
  };

  Future<void> _chooseAccent(BuildContext context) async {
    final brightness = Theme.of(context).brightness;
    final current = authController.accent;
    const own = 'custom';
    final choice = await showChoiceSheet<Object>(
      context,
      title: tr('Colour', 'Warna'),
      options: {..._accentNames, own: _ownAccentName},
      selected: current is CustomAccent ? own : current,
      leadingOf: (choice) {
        final accent = choice is AppAccent
            ? choice
            : current is CustomAccent
            ? current
            : null;
        return accent == null
            ? const _ColourWheel()
            : CircleAvatar(
                radius: 14,
                backgroundColor: accent.tokens(brightness).brandAccent,
              );
      },
    );
    if (choice is AppAccent) {
      authController.setAccent(choice);
    } else if (choice == own && context.mounted) {
      final mixed = await showAccentSheet(context, current: current);
      if (mixed != null) {
        authController.setAccent(mixed);
      }
    }
  }

  static String get _ownAccentName => tr('Your own', 'Pilih sendiri');

  Future<void> _chooseFace(BuildContext context) async {
    final face = await showFaceSheet(
      context,
      title: tr('Face', 'Wajah'),
      selected: authController.face,
    );
    if (face != null) {
      authController.setFace(face);
    }
  }

  static Map<DisplaySize, String> get _sizeNames => {
    DisplaySize.small: tr('Small', 'Kecil'),
    DisplaySize.medium: tr('Medium', 'Sedang'),
    DisplaySize.large: tr('Large', 'Besar'),
    DisplaySize.extraLarge: tr('Very large', 'Sangat besar'),
  };

  Future<void> _chooseSize(BuildContext context) async {
    final size = await showChoiceSheet(
      context,
      title: tr('Display size', 'Ukuran tampilan'),
      options: _sizeNames,
      selected: authController.displaySize,
      leadingOf: (size) => SizedBox(
        width: 28,
        child: Text(
          'Aa',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 16 * size.scale,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
    if (size != null) {
      authController.setDisplaySize(size);
    }
  }

  Future<void> _chooseIcon(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final icon = await showFaceSheet(
      context,
      title: tr('Icon on the home screen', 'Ikon di layar utama'),
      selected: authController.icon,
    );
    if (icon == null || icon == authController.icon) {
      return;
    }
    authController.setIcon(icon);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          tr(
            'The icon changes when you leave the app. Your phone may put it '
                'in another place.',
            'Ikon berganti setelah Anda keluar dari aplikasi. HP bisa '
                'memindahkan letaknya.',
          ),
        ),
      ),
    );
  }

  static Map<String, String> get _styleNames => {
    '': tr('Usual', 'Biasa'),
    'relaxed': tr('Relaxed', 'Santai'),
    'formal': tr('Formal', 'Resmi'),
    'short': tr('Short', 'Singkat'),
  };

  Future<void> _chooseStyle(BuildContext context) async {
    final style = await showChoiceSheet(
      context,
      title: tr('Way of speaking', 'Gaya bicara'),
      options: _styleNames,
      selected: controller.preferences?.speakingStyle ?? '',
    );
    if (style != null) {
      await controller.updatePreferences({
        'speaking_style': style.isEmpty ? null : style,
      });
    }
  }

  Future<void> _chooseTheme(BuildContext context) async {
    final mode = await showChoiceSheet(
      context,
      title: tr('Appearance', 'Tampilan'),
      options: _themeNames,
      selected: authController.themeMode,
    );
    if (mode != null) {
      authController.setThemeMode(mode);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      authController,
      authController.autoBackup,
      authController.appLock,
    ]),
    builder: (context, _) => SettingsPage(
      title: tr('Settings', 'Pengaturan'),
      controller: controller,
      // What the phone itself knows needs no server.
      isReady: () => true,
      builder: (context) {
        final auth = authController;
        final user = auth.currentUser;
        final preferences = controller.preferences;
        void open(Widget page) => unawaited(openSettingsPage(context, page));
        return [
          if (user != null)
            AppCard(
              children: [
                AppRow(
                  key: const Key('settings_account'),
                  minHeight: 72,
                  leading: const IconBubble(
                    LucideIcons.user,
                    JarvisHue.blue,
                    size: 44,
                  ),
                  title: user.username,
                  subtitle: auth.isOnDevice
                      ? tr(
                          'Data is kept on this phone',
                          'Data tersimpan di HP ini',
                        )
                      : user.email,
                  keepsTrailing: true,
                  trailing: Icon(
                    LucideIcons.chevronRight,
                    size: 18,
                    color: context.jarvis.textSecondary,
                  ),
                  onTap: () => open(AccountPage(authController: auth)),
                ),
              ],
            ),
          AppCard(
            title: tr('General', 'Umum'),
            children: [
              ValueRow(
                key: const Key('settings_language'),
                icon: LucideIcons.globe,
                label: tr('Language', 'Bahasa'),
                value: appLanguage.value.label,
                onTap: () => _chooseLanguage(context),
              ),
              ValueRow(
                key: const Key('settings_time_zone'),
                icon: LucideIcons.clock,
                label: tr('Time zone', 'Zona waktu'),
                value: timeZoneName(preferences?.timezone ?? ''),
                onTap: () => open(TimeZonePage(controller: controller)),
              ),
              ValueRow(
                key: const Key('settings_theme'),
                icon: LucideIcons.sunMoon,
                label: tr('Appearance', 'Tampilan'),
                value: _themeNames[auth.themeMode]!,
                onTap: () => _chooseTheme(context),
              ),
              ValueRow(
                key: const Key('settings_today_page'),
                icon: LucideIcons.layoutList,
                label: tr('Home page', 'Tampilan beranda'),
                onTap: () => open(TodayPageSettings(authController: auth)),
              ),
              ValueRow(
                key: const Key('settings_display_size'),
                icon: LucideIcons.aLargeSmall,
                label: tr('Display size', 'Ukuran tampilan'),
                value: _sizeNames[auth.displaySize]!,
                onTap: () => _chooseSize(context),
              ),
              ValueRow(
                key: const Key('settings_face'),
                icon: LucideIcons.smile,
                label: tr('Face', 'Wajah'),
                value: auth.face.label,
                onTap: () => _chooseFace(context),
              ),
              ValueRow(
                key: const Key('settings_accent'),
                icon: LucideIcons.palette,
                label: tr('Colour', 'Warna'),
                value: _accentNames[auth.accent] ?? _ownAccentName,
                onTap: () => _chooseAccent(context),
              ),
              if (auth.launcherIcon.isSupported)
                ValueRow(
                  key: const Key('settings_icon'),
                  icon: LucideIcons.appWindow,
                  label: tr('Icon on the home screen', 'Ikon di layar utama'),
                  value: auth.icon.label,
                  onTap: () => _chooseIcon(context),
                ),
              if (auth.sounds.isSupported)
                ValueRow(
                  key: const Key('settings_sounds'),
                  icon: LucideIcons.bellRing,
                  label: tr('Notification sounds', 'Suara notifikasi'),
                  onTap: () =>
                      open(NotificationSoundsPage(settings: auth.sounds)),
                ),
            ],
          ),
          AppCard(
            title: assistantName,
            children: [
              ValueRow(
                key: const Key('settings_names'),
                icon: LucideIcons.signature,
                label: tr('Names', 'Nama'),
                value: assistantName,
                onTap: preferences == null
                    ? null
                    : () => showProfileSheet(
                        context,
                        (_) => NamesSheet(controller: controller),
                      ),
              ),
              ValueRow(
                key: const Key('settings_style'),
                icon: LucideIcons.messageSquareQuote,
                label: tr('Way of speaking', 'Gaya bicara'),
                value: preferences == null
                    ? ''
                    : _styleNames[preferences.speakingStyle ?? ''] ?? '',
                onTap: preferences == null ? null : () => _chooseStyle(context),
              ),
              ValueRow(
                key: const Key('settings_ai_model'),
                icon: LucideIcons.cpu,
                label: tr('AI model', 'Model AI'),
                value: _modelValue(),
                onTap: () => open(AiModelPage(controller: controller)),
              ),
              ValueRow(
                key: const Key('settings_permissions'),
                icon: LucideIcons.shieldCheck,
                label: tr('Permissions', 'Izin tindakan'),
                value: permissionsSummary(preferences),
                onTap: () => open(PermissionsPage(controller: controller)),
              ),
              ValueRow(
                key: const Key('settings_memory'),
                icon: LucideIcons.brain,
                label: tr('Memory', 'Ingatan'),
                value: controller.hasLoaded
                    ? '${controller.activeMemoriesCount}'
                    : '',
                onTap: () => open(MemoryPage(controller: controller)),
              ),
              ValueRow(
                key: const Key('settings_suggestions'),
                icon: LucideIcons.lightbulb,
                label: tr('Suggestions', 'Saran'),
                value: preferences == null
                    ? ''
                    : proactivityName(preferences.proactivityLevel),
                onTap: () => open(SuggestionsPage(controller: controller)),
              ),
              if (onOpenOverview != null)
                ValueRow(
                  key: const Key('settings_overview'),
                  icon: LucideIcons.sunrise,
                  label: tr('Summary and routines', 'Ringkasan dan rutinitas'),
                  onTap: onOpenOverview,
                ),
              if (onOpenWeek != null)
                ValueRow(
                  key: const Key('settings_week'),
                  icon: LucideIcons.calendarCheck,
                  label: tr('Your week', 'Minggu Anda'),
                  onTap: onOpenWeek,
                ),
              if (onOpenAchievements != null)
                ValueRow(
                  key: const Key('settings_achievements'),
                  icon: LucideIcons.trophy,
                  label: tr('Achievements', 'Pencapaian'),
                  onTap: onOpenAchievements,
                ),
              if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
                ValueRow(
                  key: const Key('settings_shortcut'),
                  icon: LucideIcons.squareArrowOutUpRight,
                  label: tr('Shortcut on home screen', 'Pintasan layar utama'),
                  onTap: () =>
                      showProfileSheet(context, (_) => const ShortcutSheet()),
                ),
              ValueListenableBuilder(
                valueListenable: speechSettings,
                builder: (context, speech, _) => ValueRow(
                  key: const Key('settings_speech'),
                  icon: LucideIcons.volume2,
                  label: tr('Spoken replies', 'Jawaban bersuara'),
                  value: speech.replies.label,
                  onTap: () =>
                      open(SpeechPage(storage: auth.apiClient.storage)),
                ),
              ),
              if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
                ValueRow(
                  key: const Key('settings_quick_voice'),
                  icon: LucideIcons.audioLines,
                  label: tr('Quick voice', 'Suara cepat'),
                  onTap: () => open(
                    SubPage(
                      title: tr('Quick voice', 'Suara cepat'),
                      children: const [QuickVoiceCard()],
                    ),
                  ),
                ),
            ],
          ),
          AppCard(
            title: 'Data',
            children: [
              ValueRow(
                key: const Key('settings_app_lock'),
                icon: LucideIcons.lockKeyhole,
                label: tr('App lock', 'Kunci aplikasi'),
                value: auth.appLock.isOn
                    ? tr('On', 'Aktif')
                    : tr('Off', 'Mati'),
                onTap: () => open(AppLockPage(authController: auth)),
              ),
              if (auth.isOnDevice)
                ValueRow(
                  key: const Key('settings_backup'),
                  icon: LucideIcons.hardDriveDownload,
                  label: tr('Backup', 'Cadangan'),
                  value: auth.autoBackup.failure != null
                      ? tr('Failed', 'Gagal')
                      : auth.autoBackup.isOn
                      ? tr('Automatic', 'Otomatis')
                      : auth.isBackupOverdue
                      ? tr('Due now', 'Perlu dibuat')
                      : '',
                  onTap: () => open(BackupPage(authController: auth)),
                ),
              ValueRow(
                key: const Key('settings_connections'),
                icon: LucideIcons.plug,
                label: tr('Connected apps', 'Aplikasi terhubung'),
                value: _connectionsValue(),
                onTap: () => open(ConnectionsPage(controller: controller)),
              ),
              ValueRow(
                key: const Key('settings_history'),
                icon: LucideIcons.history,
                label: tr('Activity', 'Riwayat aktivitas'),
                onTap: () => open(AuditLogPage(controller: controller)),
              ),
            ],
          ),
        ];
      },
    ),
  );

  String _modelValue() {
    if (!controller.hasLoaded) {
      return '';
    }
    final main = controller.llmSlots.where((slot) => slot.slot == 'smart');
    return main.any(isModelReady)
        ? tr('Ready', 'Siap')
        : tr('Not set up', 'Belum diatur');
  }

  String _connectionsValue() {
    final connected = [
      for (final IntegrationCatalogItem(:connection, :displayName)
          in controller.integrations)
        if (connection?.isConnected ?? false) displayName,
    ];
    return switch (connected) {
      [] => controller.hasLoaded ? tr('None', 'Belum ada') : '',
      [final only] => only,
      _ => '${connected.length}',
    };
  }
}

/// Stands for a colour that is still to be mixed.
class _ColourWheel extends StatelessWidget {
  const _ColourWheel();

  @override
  Widget build(BuildContext context) => const SizedBox.square(
    dimension: 28,
    child: DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: SweepGradient(
          colors: [
            Color(0xFFE5484D),
            Color(0xFFF5D90A),
            Color(0xFF30A46C),
            Color(0xFF0091FF),
            Color(0xFF8E4EC6),
            Color(0xFFE5484D),
          ],
        ),
      ),
    ),
  );
}
