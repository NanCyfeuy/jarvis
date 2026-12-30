import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'ai_key_page.dart';
import 'ai_services.dart';
import 'ai_slots_page.dart';
import 'profile_controller.dart';
import 'settings_page.dart';

LlmSlotConfig _mainSlot(ProfileController controller) =>
    controller.llmSlots.firstWhere(
      (slot) => slot.slot == 'smart',
      orElse: () => LlmSlotConfig.unconfigured('smart'),
    );

/// The AI service that JARVIS uses, or the list to choose one from.
class AiModelPage extends StatefulWidget {
  const AiModelPage({super.key, required this.controller});

  final ProfileController controller;

  @override
  State<AiModelPage> createState() => _AiModelPageState();
}

class _AiModelPageState extends State<AiModelPage> {
  ProfileController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    // Before the page listens, so that this does not build it during a build.
    if (!controller.hasLoaded && !controller.isLoading) {
      unawaited(controller.load());
    }
  }

  LlmSlotConfig get _main => _mainSlot(controller);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final isKnown =
          controller.hasLoaded &&
          (controller.llmSlots.isNotEmpty || controller.errorMessage == null);
      final isConnecting = isKnown && !isModelReady(_main);
      return SettingsPage(
        title: isConnecting
            ? tr('Connect AI', 'Hubungkan AI')
            : tr('AI model', 'Model AI'),
        controller: controller,
        builder: (context) => isConnecting
            ? _serviceList(context, controller)
            : _connection(),
      );
    },
  );

  Future<void> _chooseModel() async {
    final slot = _main;
    const other = '';
    final service = aiServiceOf(slot.provider);
    if (service == null) {
      return showModelForm(context, controller, slot);
    }
    final id = await showChoiceSheet(
      context,
      title: tr('Model', 'Model'),
      options: {
        for (final model in service.models) model.id: model.name,
        slot.modelName: aiModelName(slot.provider, slot.modelName),
        other: tr('Another model', 'Model lain'),
      },
      selected: slot.modelName,
    );
    if (id == null || id == slot.modelName || !mounted) {
      return;
    }
    if (id == other) {
      return showModelForm(context, controller, slot);
    }
    await controller.saveLlmSlot(
      slot: slot.slot,
      provider: slot.provider,
      modelName: id,
      baseUrl: slot.baseUrl,
    );
  }

  Future<void> _disconnect() async {
    final name = aiServiceName(_main.provider);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Disconnect $name?', 'Putuskan $name?')),
        content: Text(
          tr(
            'The stored key is deleted, and $assistantName cannot answer until you '
                'connect a service again. The key itself stays valid on the '
                'site of $name.',
            'Kunci yang tersimpan dihapus, dan $assistantName tidak bisa menjawab '
                'sampai Anda menghubungkan layanan lagi. Kuncinya sendiri tetap '
                'berlaku di situs $name.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Cancel', 'Batal')),
          ),
          TextButton(
            key: const Key('ai_disconnect_confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: context.jarvis.semanticDanger,
            ),
            child: Text(tr('Disconnect', 'Putuskan')),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.disconnectLlm();
    }
  }

  List<Widget> _connection() {
    final slot = _main;
    if (!isModelReady(slot)) {
      return const [];
    }
    final isOwn = slot.source == 'db';
    final isTesting = controller.testingSlot == slot.slot;
    void open(Widget page) => unawaited(openSettingsPage(context, page));
    return [
      AppCard(children: [_ConnectionState(slot, controller.lastTestResult)]),
      AppCard(
        children: [
          ValueRow(
            key: const Key('ai_model'),
            icon: LucideIcons.cpu,
            label: 'Model',
            value: aiModelName(slot.provider, slot.modelName),
            onTap: isOwn ? _chooseModel : null,
          ),
          ValueRow(
            key: const Key('ai_test'),
            icon: LucideIcons.activity,
            label: isTesting
                ? tr('Testing...', 'Menguji...')
                : tr('Test the connection', 'Uji sambungan'),
            onTap: controller.testingSlot != null
                ? null
                : () => controller.testLlmSlot(slot.slot),
          ),
          if (isOwn && slot.hasApiKey && aiServiceOf(slot.provider) != null)
            ValueRow(
              key: const Key('ai_replace_key'),
              icon: LucideIcons.keyRound,
              label: tr('Replace the key', 'Ganti kunci'),
              onTap: () => open(
                AiKeyPage(
                  controller: controller,
                  service: aiServiceOf(slot.provider)!,
                  current: slot,
                ),
              ),
            ),
          ValueRow(
            key: const Key('ai_change_service'),
            icon: LucideIcons.arrowLeftRight,
            label: tr('Change the service', 'Ganti layanan'),
            onTap: () => open(_ServicePage(controller: controller)),
          ),
          if (isOwn)
            ValueRow(
              key: const Key('ai_disconnect'),
              icon: LucideIcons.unplug,
              label: tr('Disconnect', 'Putuskan'),
              onTap: controller.isSubmitting ? null : _disconnect,
            ),
        ],
      ),
      AppCard(
        children: [
          ValueRow(
            key: const Key('ai_all_settings'),
            icon: LucideIcons.settings2,
            label: tr('All settings', 'Semua pengaturan'),
            onTap: () => open(AiSlotsPage(controller: controller)),
          ),
        ],
      ),
      SettingsNote(
        isOwn
            ? tr(
                'The key is stored locked and is not shown again. All settings '
                    'holds the server address and a second model for small jobs.',
                'Kunci disimpan terkunci dan tidak ditampilkan lagi. Di Semua '
                    'pengaturan ada alamat server dan model kedua untuk '
                    'pekerjaan kecil.',
              )
            : tr(
                'This model comes from the settings of your server. Change the '
                    'service to use a key of your own.',
                'Model ini berasal dari pengaturan server Anda. Ganti layanan '
                    'untuk memakai kunci sendiri.',
              ),
      ),
    ];
  }
}

/// Whether the service answers, as far as it is known.
class _ConnectionState extends StatelessWidget {
  const _ConnectionState(this.slot, this.lastTest);

  final LlmSlotConfig slot;
  final LlmSlotTestResult? lastTest;

  @override
  Widget build(BuildContext context) {
    final test = lastTest?.slot == slot.slot ? lastTest : null;
    final name = aiServiceName(slot.provider);
    final hasFailed = test?.ok == false;
    return AppRow(
      key: const Key('ai_state'),
      minHeight: 72,
      leading: IconBubble(
        hasFailed ? LucideIcons.circleAlert : LucideIcons.circleCheck,
        hasFailed ? JarvisHue.red : JarvisHue.green,
      ),
      title: switch (test?.ok) {
        true => tr('$name is ready', '$name siap dipakai'),
        false => tr('$name does not work yet', '$name belum bisa dipakai'),
        null => tr('$name is connected', '$name terhubung'),
      },
      subtitleWidget: Semantics(
        liveRegion: true,
        child: Text(
          switch (test) {
            LlmSlotTestResult(ok: true) => tr(
              'Tried just now, and it works',
              'Baru saja dicoba dan berhasil',
            ),
            LlmSlotTestResult() => aiFailureText(
              test.provider,
              test.reason,
              test.message,
            ),
            null => tr('The key is stored', 'Kuncinya sudah tersimpan'),
          },
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    );
  }
}

/// Chooses another service while one is connected.
class _ServicePage extends StatelessWidget {
  const _ServicePage({required this.controller});

  final ProfileController controller;

  @override
  Widget build(BuildContext context) => SettingsPage(
    title: tr('Connect AI', 'Hubungkan AI'),
    controller: controller,
    builder: (context) => _serviceList(
      context,
      controller,
      onConnected: () => Navigator.of(context).pop(),
    ),
  );
}

List<Widget> _serviceList(
  BuildContext context,
  ProfileController controller, {
  VoidCallback? onConnected,
}) => [
  SettingsNote(
    tr(
      'Step 1 of 2. Choose the service you have a key for, or want to make '
          'one at.',
      'Langkah 1 dari 2. Pilih layanan yang kuncinya Anda punya atau ingin '
          'Anda buat.',
    ),
  ),
  AppCard(
    children: [
      for (final service in aiServices)
        AppRow(
          key: Key('ai_service_${service.provider}'),
          leading: const IconBubble(LucideIcons.sparkles, JarvisHue.blue),
          title: service.name,
          subtitle: service.family(),
          keepsTrailing: true,
          trailing: const _Chevron(),
          onTap: () async {
            final isConnected = await Navigator.of(context).push(
              MaterialPageRoute<bool>(
                builder: (_) =>
                    AiKeyPage(controller: controller, service: service),
              ),
            );
            if (isConnected == true && context.mounted) {
              onConnected?.call();
            }
          },
        ),
    ],
  ),
  AppCard(
    children: [
      AppRow(
        key: const Key('ai_service_other'),
        leading: const IconBubble(LucideIcons.settings2, JarvisHue.grey),
        title: tr('Another service', 'Layanan lain'),
        subtitle: tr(
          'Fill in the address and the model yourself',
          'Isi alamat dan model sendiri',
        ),
        keepsTrailing: true,
        trailing: const _Chevron(),
        onTap: () async {
          final slot = _mainSlot(controller);
          await showModelForm(context, controller, slot);
          final isChanged = !identical(slot, _mainSlot(controller));
          if (isChanged && context.mounted) {
            onConnected?.call();
          }
        },
      ),
    ],
  ),
];

class _Chevron extends StatelessWidget {
  const _Chevron();

  @override
  Widget build(BuildContext context) => Icon(
    LucideIcons.chevronRight,
    size: 18,
    color: context.jarvis.textSecondary,
  );
}
