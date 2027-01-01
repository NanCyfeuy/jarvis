import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/utils/action_titles.dart';
import '../../core/voice/voice_service.dart';

/// More than this is tiring to listen to.
const _mostCharacters = 300;
const _mostDetail = 160;

/// Whether approving this needs more than a plain yes.
bool needsClearYes(InlineActionItem action) =>
    action.actionType.startsWith('delete_') ||
    action.actionType == 'send_email' ||
    action.riskLevel == 'high' ||
    action.payload['is_final'] == true;

List<InlineActionItem> pendingActions(ChatMessageItem message) => [
  for (final action in message.inlineActions)
    if (action.isApprovalCard && action.status == 'pending') action,
];

/// The beginning of [text] in whole sentences.
String _shorten(String text, int most) {
  if (text.length <= most) {
    return text;
  }
  final kept = StringBuffer();
  for (final sentence in text.split(RegExp(r'(?<=[.!?])\s+'))) {
    if (kept.length + sentence.length > most) {
      break;
    }
    kept.write(kept.isEmpty ? sentence : ' $sentence');
  }
  if (kept.isEmpty) {
    final space = text.lastIndexOf(' ', most);
    kept.write('${text.substring(0, space > 0 ? space : most)}…');
  }
  return '$kept';
}

String _sentence(String text) =>
    text.isEmpty || RegExp(r'[.!?…:]$').hasMatch(text) ? text : '$text.';

/// What an action would do, for somebody who does not look at its card.
String _describe(InlineActionItem action) {
  String field(String key) => '${action.payload[key] ?? ''}'.trim();
  final name = field('title');
  final title = switch (action.actionType) {
    // Their titles say that it was done.
    'create_task' when action.status == 'pending' && name.isNotEmpty => tr(
      'Add the task “$name”',
      'Tambah tugas “$name”',
    ),
    'create_reminder' when action.status == 'pending' && name.isNotEmpty => tr(
      'Add the reminder “$name”',
      'Tambah pengingat “$name”',
    ),
    _ => action.createdItem?.displayTitle ?? action.summary,
  };
  final detail = action.actionType == 'send_email'
      ? [
          if (field('to').isNotEmpty)
            tr('to ${field('to')}', 'kepada ${field('to')}'),
          if (field('subject').isNotEmpty)
            tr('about ${field('subject')}', 'tentang ${field('subject')}'),
        ].join(', ')
      : featureActionDetail(action.actionType, action.payload) ?? '';
  final spoken = sanitizeTextForSpeech(sentencesOfLines(detail));
  final short = _shorten(spoken, _mostDetail);
  return [
    _sentence(sanitizeTextForSpeech(title)),
    if (short.isNotEmpty) _sentence(short),
    if (short.length < spoken.length)
      tr('The rest is on the screen.', 'Rincian lainnya ada di layar.'),
  ].join(' ');
}

/// Asks about [pending]. A deletion says which words it needs.
String approvalQuestion(List<InlineActionItem> pending) => pending.length == 1
    ? tr('Approve or reject?', 'Setuju atau tolak?')
    : tr('Approve all or reject all?', 'Setuju semua atau tolak semua?');

/// The gist of [message] to be heard. [asks] when an answer can be spoken.
String spokenReply(ChatMessageItem message, {required bool asks}) {
  final content = sanitizeTextForSpeech(sentencesOfLines(message.content));
  final gist = _shorten(content, _mostCharacters);
  final pending = pendingActions(message);
  return [
    if (gist.isNotEmpty) _sentence(gist),
    if (gist.length < content.length)
      tr('The rest is on the screen.', 'Selengkapnya ada di layar.'),
    if (gist.isEmpty)
      for (final action in message.inlineActions)
        if (action.status == 'executed')
          tr('Done: ${_describe(action)}', 'Selesai: ${_describe(action)}'),
    if (pending.length > 3)
      tr(
        '${pending.length} actions wait for you.',
        '${pending.length} tindakan menunggu izin Anda.',
      )
    else
      for (final action in pending) _describe(action),
    if (pending.isNotEmpty)
      // More than what was read out has to be looked at.
      asks && pending.length <= 3
          ? approvalQuestion(pending)
          : tr('Decide on the screen.', 'Putuskan di layar.'),
  ].join(' ');
}
