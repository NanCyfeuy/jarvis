import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'ai_services.dart';
import 'profile_controller.dart';
import 'settings_page.dart';

/// Asks for the key of [service], tries it and stores it. Closes with true
/// when the service is connected.
class AiKeyPage extends StatefulWidget {
  const AiKeyPage({
    super.key,
    required this.controller,
    required this.service,
    this.current,
  });

  final ProfileController controller;
  final AiService service;

  /// The connection that only gets a new key and keeps its model.
  final LlmSlotConfig? current;

  @override
  State<AiKeyPage> createState() => _AiKeyPageState();
}

class _AiKeyPageState extends State<AiKeyPage> {
  final _key = TextEditingController();
  bool _isBusy = false;
  bool _showsKey = false;
  bool _canSaveUntried = false;
  String? _error;

  AiService get _service => widget.service;
  String get _model => widget.current?.modelName ?? _service.models.first.id;
  String? get _baseUrl => widget.current?.baseUrl;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  void _showError(String? error, {bool canSaveUntried = false}) => setState(() {
    _isBusy = false;
    _error = error ?? tr('That did not work. Try again.', 'Gagal. Coba lagi.');
    _canSaveUntried = canSaveUntried;
  });

  Future<void> _openKeyPage() async {
    final uri = Uri.parse(_service.keyPage);
    var isOpen = false;
    try {
      isOpen = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!isOpen && mounted) {
      _showError(
        tr(
          'The browser could not be opened. The page is $uri',
          'Peramban tidak bisa dibuka. Halamannya $uri',
        ),
      );
    }
  }

  Future<void> _paste() async {
    String? text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } catch (_) {}
    if (!mounted) {
      return;
    }
    if (text == null || text.trim().isEmpty) {
      _showError(
        tr(
          'Nothing was copied yet. Copy the key first.',
          'Belum ada yang disalin. Salin kuncinya dulu.',
        ),
      );
      return;
    }
    _key.text = text.trim();
    _forgetError();
  }

  void _forgetError() => setState(() {
    _error = null;
    _canSaveUntried = false;
  });

  /// A key has no spaces, but a copied one can bring some along.
  String _readKey() => _key.text.replaceAll(RegExp(r'\s'), '');

  Future<void> _check() async {
    final key = _readKey();
    if (key.isEmpty) {
      _showError(tr('Paste the key first.', 'Tempel kuncinya dulu.'));
      return;
    }
    setState(() {
      _isBusy = true;
      _error = null;
    });
    final result = await widget.controller.checkLlm(
      provider: _service.provider,
      modelName: _model,
      baseUrl: _baseUrl,
      apiKey: key,
    );
    if (!mounted) {
      return;
    }
    if (!result.ok) {
      _showError(
        aiFailureText(_service.provider, result.reason, result.message),
        canSaveUntried: const {
          'quota',
          'network',
          'busy',
        }.contains(result.reason),
      );
    } else {
      await _save(key, checked: result);
    }
  }

  Future<void> _save(String key, {LlmSlotTestResult? checked}) async {
    setState(() => _isBusy = true);
    final isSaved = await widget.controller.connectLlm(
      provider: _service.provider,
      modelName: _model,
      baseUrl: _baseUrl,
      apiKey: key,
      checked: checked,
    );
    if (!mounted) {
      return;
    }
    if (isSaved) {
      Navigator.of(context).pop(true);
    } else {
      _showError(widget.controller.errorMessage);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final isReplacing = widget.current != null;
    final error = _error;
    return SubPage(
      title: isReplacing
          ? tr('Replace the key', 'Ganti kunci')
          : tr('Connect ${_service.name}', 'Hubungkan ${_service.name}'),
      button: MainButton(
        key: const Key('ai_key_save'),
        label: tr('Check and save', 'Periksa dan simpan'),
        isBusy: _isBusy,
        onPressed: _check,
      ),
      children: [
        if (!isReplacing)
          SettingsNote(tr('Step 2 of 2', 'Langkah 2 dari 2')),
        AppCard(
          children: [
            AppRow(
              key: const Key('ai_key_page'),
              leading: Icon(
                LucideIcons.externalLink,
                size: 22,
                color: tokens.textPrimary,
              ),
              title: tr(
                'Make a key at ${_service.name}',
                'Buat kunci di situs ${_service.name}',
              ),
              subtitle: tr(
                'Opens in the browser. Copy the key there.',
                'Terbuka di peramban, lalu salin kuncinya',
              ),
              keepsTrailing: true,
              trailing: Icon(
                LucideIcons.chevronRight,
                size: 18,
                color: tokens.textSecondary,
              ),
              onTap: _openKeyPage,
            ),
          ],
        ),
        AppCard(
          title: tr('API key', 'Kunci API'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    key: const Key('ai_key_field'),
                    controller: _key,
                    enabled: !_isBusy,
                    obscureText: !_showsKey,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      hintText: tr('Paste it here', 'Tempel di sini'),
                      suffixIcon: IconButton(
                        tooltip: _showsKey
                            ? tr('Hide', 'Sembunyikan')
                            : tr('Show', 'Tampilkan'),
                        onPressed: () => setState(() => _showsKey = !_showsKey),
                        icon: Icon(
                          _showsKey ? LucideIcons.eyeOff : LucideIcons.eye,
                          size: 20,
                        ),
                      ),
                    ),
                    onChanged: (_) => _forgetError(),
                    onSubmitted: (_) => _check(),
                  ),
                  const SizedBox(height: JarvisSpacing.buttonGap),
                  OutlinedButton(
                    key: const Key('ai_key_paste'),
                    onPressed: _isBusy ? null : _paste,
                    child: Text(tr('Paste', 'Tempel')),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (error != null)
          Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    LucideIcons.circleAlert,
                    size: 20,
                    color: tokens.semanticDanger,
                  ),
                  const SizedBox(width: JarvisSpacing.buttonGap),
                  Expanded(
                    child: Text(
                      error,
                      key: const Key('ai_key_error'),
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.semanticDanger,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (_canSaveUntried && !_isBusy)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const Key('ai_key_save_untried'),
              onPressed: () => _save(_readKey()),
              child: Text(tr('Save without checking', 'Simpan tanpa diperiksa')),
            ),
          ),
        SettingsNote(
          tr(
            '$assistantName fills in the address and the model '
                '(${aiModelName(_service.provider, _model)}), and tries the key '
                'with one small request. The key is stored locked.',
            '$assistantName mengisi alamat dan modelnya '
                '(${aiModelName(_service.provider, _model)}), lalu mencoba kunci '
                'dengan satu permintaan kecil. Kunci disimpan terkunci.',
          ),
        ),
      ],
    );
  }
}
