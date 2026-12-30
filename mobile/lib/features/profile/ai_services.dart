import '../../core/l10n.dart';

/// A language model of a service, as its API names it.
class AiModel {
  const AiModel(this.id, this.name);

  final String id;
  final String name;
}

/// A service that JARVIS can use with nothing but a key.
class AiService {
  const AiService({
    required this.provider,
    required this.name,
    required this.family,
    required this.keyPage,
    required this.models,
  });

  /// As the server names it. The server also knows its address.
  final String provider;
  final String name;

  /// What people know the service for.
  final String Function() family;

  /// Where a key is made.
  final String keyPage;

  /// The first one is used until another is chosen. All of them can use the
  /// tools of JARVIS through the API that the server calls.
  final List<AiModel> models;
}

/// Names and pages as in the documentation of each service, December 2026:
/// aistudio.google.com/docs/models, developers.openai.com/api/docs/models,
/// platform.claude.com/docs/en/models/overview and openrouter.ai/docs.
final List<AiService> aiServices = [
  AiService(
    provider: 'gemini',
    name: 'Google',
    family: () => tr('Gemini, also free of charge', 'Gemini, ada yang gratis'),
    keyPage: 'https://aistudio.google.com/apikey',
    models: const [
      AiModel('gemini-3.5-flash-lite', 'Gemini 3.5 Flash-Lite'),
      AiModel('gemini-helium', 'Gemini Helium'),
      AiModel('gemini-4-neon', 'Gemini 4 Neon'),
    ],
  ),
  AiService(
    provider: 'openai',
    name: 'OpenAI',
    family: () => 'GPT',
    keyPage: 'https://platform.openai.com/settings/organization/api-keys',
    models: const [
      AiModel('gpt-6-luna', 'GPT-6 Luna'),
      AiModel('gpt-5.6-terra', 'GPT-5.6 Terra'),
    ],
  ),
  AiService(
    provider: 'anthropic',
    name: 'Anthropic',
    family: () => 'Claude',
    keyPage: 'https://platform.claude.com/keys/api-keys',
    models: const [
      AiModel('claude-haiku-5-5', 'Claude Haiku 5.5'),
      AiModel('claude-sonnet-5-6', 'Claude Sonnet 5.6'),
      AiModel('claude-opus-5-6', 'Claude Opus 5.6'),
    ],
  ),
  AiService(
    provider: 'openrouter',
    name: 'OpenRouter',
    family: () =>
        tr('Many models with one key', 'Banyak model dengan satu kunci'),
    keyPage: 'https://openrouter.ai/keys',
    models: const [
      AiModel('google/gemini-3.5-flash-lite', 'Gemini 3.5 Flash-Lite'),
      AiModel('anthropic/claude-haiku-5.5', 'Claude Haiku 5.5'),
      AiModel('openrouter/free', 'Free Models Router'),
      AiModel('openrouter/auto', 'Auto Router'),
    ],
  ),
];

AiService? aiServiceOf(String provider) {
  for (final service in aiServices) {
    if (service.provider == provider) {
      return service;
    }
  }
  return null;
}

/// The name of a service, also of one that needs the full form.
String aiServiceName(String provider) =>
    aiServiceOf(provider)?.name ??
    (provider == 'ollama' ? 'Ollama' : provider);

String aiModelName(String provider, String id) {
  for (final model in aiServiceOf(provider)?.models ?? const <AiModel>[]) {
    if (model.id == id) {
      return model.name;
    }
  }
  return id;
}

/// What went wrong with a request to [provider] and what helps. [reason] comes
/// from the server; [message] is what the service itself said.
String aiFailureText(String provider, String? reason, String message) {
  final name = aiServiceName(provider);
  return switch (reason) {
    'key' => tr(
      '$name does not know this key. Copy it again, all of it. A key made '
          'just now can need a minute.',
      '$name tidak mengenali kunci ini. Salin lagi sampai lengkap. Kunci yang '
          'baru dibuat kadang perlu satu menit.',
    ),
    'refused' => tr(
      '$name refuses this key. Check on its site that the key and the account '
          'are active.',
      '$name menolak kunci ini. Periksa di situsnya apakah kunci dan akunnya '
          'aktif.',
    ),
    'quota' => tr(
      'Your quota at $name is used up, or there were too many requests. Wait a '
          'while, or check the quota on its site.',
      'Kuota Anda di $name habis, atau permintaannya terlalu banyak. Tunggu '
          'dulu, atau periksa kuota di situsnya.',
    ),
    'network' => tr(
      '$name could not be reached. Check the internet connection.',
      '$name tidak bisa dihubungi. Periksa sambungan internet.',
    ),
    'model' => tr(
      '$name does not offer this model. Choose another one.',
      '$name tidak menyediakan model ini. Pilih model lain.',
    ),
    'busy' => tr(
      '$name is busy right now. Try again in a moment.',
      '$name sedang sibuk. Coba lagi sebentar lagi.',
    ),
    'app' => message,
    _ => tr(
      '$name answered: ${_detail(message)}',
      '$name menjawab: ${_detail(message)}',
    ),
  };
}

/// The words in the answer of a service, without the code around them.
String _detail(String message) =>
    RegExp(r'"message"\s*:\s*"((?:[^"\\]|\\.)+)"')
        .firstMatch(message)
        ?.group(1) ??
    message;
