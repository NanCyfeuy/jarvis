import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'ai_services.dart';
import 'profile_controller.dart';
import 'profile_sheet.dart';
import 'settings_page.dart';

bool isModelReady(LlmSlotConfig slot) =>
    slot.isActive && slot.source != 'unconfigured';

String _slotName(String slot) => switch (slot) {
  'smart' => tr('Main model', 'Model utama'),
  'fast' => tr('Fast model', 'Model cepat'),
  _ => slot,
};

/// The full form for the model in [slot]: also a model without a list, or a
/// server of one's own.
Future<void> showModelForm(
  BuildContext context,
  ProfileController controller,
  LlmSlotConfig slot,
) => showProfileSheet(
  context,
  (_) => _ModelSheet(controller: controller, slot: slot),
);

/// Every setting of the two language models that JARVIS talks to.
class AiSlotsPage extends StatelessWidget {
  const AiSlotsPage({super.key, required this.controller});

  final ProfileController controller;

  List<LlmSlotConfig> get _slots {
    final slots = {for (final slot in controller.llmSlots) slot.slot: slot};
    return [
      for (final name in {'smart', 'fast', ...slots.keys})
        slots[name] ?? LlmSlotConfig.unconfigured(name),
    ];
  }

  static String _keyText(LlmSlotConfig slot) {
    if (slot.maskedApiKey.isNotEmpty) {
      return slot.maskedApiKey;
    }
    if (slot.hasApiKey) {
      return tr('Saved', 'Tersimpan');
    }
    return slot.provider == 'ollama'
        ? tr('Not needed', 'Tidak perlu')
        : tr('Not set', 'Belum diisi');
  }

  @override
  Widget build(BuildContext context) => SettingsPage(
    title: tr('All settings', 'Semua pengaturan'),
    controller: controller,
    builder: (context) {
      final result = controller.lastTestResult;
      return [
        for (final slot in _slots)
          AppCard(
            title: _slotName(slot.slot),
            children: [
              ValueRow(
                key: Key('profile_edit_slot_${slot.slot}'),
                label: isModelReady(slot)
                    ? slot.modelName
                    : tr('Set up', 'Atur model'),
                value: isModelReady(slot) ? slot.provider : '',
                onTap: () => showModelForm(context, controller, slot),
              ),
              if (isModelReady(slot)) ...[
                ValueRow(label: 'API key', value: _keyText(slot)),
                AppRow(
                  key: Key('profile_test_${slot.slot}_button'),
                  title: controller.testingSlot == slot.slot
                      ? tr('Testing...', 'Menguji...')
                      : tr('Test the connection', 'Uji sambungan'),
                  titleStyle: TextStyle(color: context.jarvis.brandAccent),
                  subtitleWidget: result == null || result.slot != slot.slot
                      ? null
                      : _TestResult(result),
                  onTap: controller.testingSlot != null
                      ? null
                      : () => controller.testLlmSlot(slot.slot),
                ),
              ],
            ],
          ),
        SettingsNote(
          tr(
            '$assistantName uses your own API key, for example from Google AI Studio. '
                'The fast model does small jobs; without one, the main model '
                'does them.',
            '$assistantName memakai API key milik Anda, misalnya dari Google AI '
                'Studio. Model cepat untuk pekerjaan kecil; tanpa itu, model '
                'utama yang mengerjakannya.',
          ),
        ),
      ];
    },
  );
}

class _TestResult extends StatelessWidget {
  const _TestResult(this.result);

  final LlmSlotTestResult result;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return Semantics(
      liveRegion: true,
      child: Text(
        result.ok
            ? tr(
                'Works, answered in ${result.latencyMs} ms',
                'Berhasil, dijawab dalam ${result.latencyMs} ms',
              )
            : aiFailureText(result.provider, result.reason, result.message),
        key: const Key('model_test_result'),
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: result.ok ? tokens.semanticSuccess : tokens.semanticDanger,
        ),
      ),
    );
  }
}

class _ModelSheet extends StatefulWidget {
  const _ModelSheet({required this.controller, required this.slot});

  final ProfileController controller;
  final LlmSlotConfig slot;

  @override
  State<_ModelSheet> createState() => _ModelSheetState();
}

class _ModelSheetState extends State<_ModelSheet> {
  static const _providers = {
    'gemini': 'Gemini',
    'openai': 'OpenAI',
    'anthropic': 'Anthropic',
    'openrouter': 'OpenRouter',
    'ollama': 'Ollama',
  };

  late final _model = TextEditingController(
    text: widget.slot.source == 'unconfigured' ? '' : widget.slot.modelName,
  );
  late final _baseUrl = TextEditingController(text: widget.slot.baseUrl);
  final _apiKey = TextEditingController();
  late String _provider = _providers.containsKey(widget.slot.provider)
      ? widget.slot.provider
      : 'gemini';
  bool _isSaving = false;
  bool _showsKey = false;
  String? _error;

  @override
  void dispose() {
    _model.dispose();
    _baseUrl.dispose();
    _apiKey.dispose();
    super.dispose();
  }

  Future<void> _submit(Future<bool> Function() send) async {
    if (_isSaving) {
      return;
    }
    setState(() {
      _isSaving = true;
      _error = null;
    });
    final isDone = await send();
    if (!mounted) {
      return;
    }
    setState(() {
      _isSaving = false;
      _error = isDone ? null : widget.controller.errorMessage;
    });
    if (isDone) {
      closeProfileSheet(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final slot = widget.slot;
    return ProfileFormSheet(
      title: _slotName(slot.slot),
      fields: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final MapEntry(key: id, value: name) in _providers.entries)
              ChoicePill(
                key: Key('llm_provider_$id'),
                label: name,
                isSelected: _provider == id,
                onTap: () => setState(() => _provider = id),
              ),
          ],
        ),
        TextField(
          key: const Key('llm_model_field'),
          controller: _model,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: tr('Model name', 'Nama model'),
            hintText: _provider == 'gemini' ? 'gemini-3.5-flash-lite' : null,
          ),
        ),
        TextField(
          key: const Key('llm_api_key_field'),
          controller: _apiKey,
          obscureText: !_showsKey,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: 'API key',
            suffixIcon: IconButton(
              tooltip: _showsKey ? tr('Hide', 'Sembunyikan') : tr('Show', 'Tampilkan'),
              onPressed: () => setState(() => _showsKey = !_showsKey),
              icon: Icon(
                _showsKey ? LucideIcons.eyeOff : LucideIcons.eye,
                size: 20,
              ),
            ),
            helperMaxLines: 2,
            helperText: slot.hasApiKey
                ? tr(
                    'Leave empty to keep ${slot.maskedApiKey}',
                    'Kosongkan untuk tetap memakai ${slot.maskedApiKey}',
                  )
                : _provider == 'ollama'
                ? tr('Not needed for Ollama', 'Tidak perlu untuk Ollama')
                : null,
          ),
        ),
        TextField(
          key: const Key('llm_base_url_field'),
          controller: _baseUrl,
          autocorrect: false,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            labelText: tr('Server address (optional)', 'Alamat server (opsional)'),
            helperMaxLines: 2,
            helperText: tr(
              'Only for a server of your own',
              'Hanya untuk server milik sendiri',
            ),
          ),
        ),
      ],
      error: _error,
      errorKey: const Key('llm_error'),
      saveKey: const Key('llm_save_button'),
      saveLabel: tr('Save', 'Simpan'),
      saving: _isSaving,
      onSave: () => _submit(
        () => widget.controller.saveLlmSlot(
          slot: slot.slot,
          provider: _provider,
          modelName: _model.text,
          baseUrl: _baseUrl.text,
          apiKey: _apiKey.text,
        ),
      ),
      secondaryAction: slot.source == 'db'
          ? TextButton(
              key: const Key('llm_delete_button'),
              onPressed: _isSaving
                  ? null
                  : () => _submit(
                      () => widget.controller.resetLlmSlot(slot.slot),
                    ),
              style: TextButton.styleFrom(
                foregroundColor: context.jarvis.semanticDanger,
              ),
              child: Text(tr('Remove this model', 'Hapus model ini')),
            )
          : null,
    );
  }
}
